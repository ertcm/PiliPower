// SPDX-License-Identifier: GPL-3.0
// Inference adapted from Tomorisuki2333/PiliPlus 66bda9d, YubaguLocalOnnx.kt.
// Model provenance, modifications and licenses in assets/licenses/reply_filter.txt.
package com.example.piliplus.yubagu

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.Process
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.nio.LongBuffer
import java.security.MessageDigest
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.ScheduledThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.zip.ZipFile
import kotlin.math.exp

/** A single background lane owns every session and closes it after inactivity.
 * The application loads only Play/Gradle-packaged native code. No downloaded
 * runtime, arbitrary path, network request, log output or companion service. */
class ReplyInference(context: Context, engine: FlutterEngine) {
    private val dir = File(context.filesDir, "reply_filter")
    private val active = File(dir, "v4.zip")
    private val candidate = File(dir, "v4.pending")
    private val ui = Handler(Looper.getMainLooper())
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "pilipower/reply_filter")
    private val tasks = ScheduledThreadPoolExecutor(1) { action ->
        Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
            action.run()
        }, "ReplyInference")
    }.apply {
        removeOnCancelPolicy = true
        setKeepAliveTime(90, TimeUnit.SECONDS)
        allowCoreThreadTimeOut(true)
    }
    @Volatile private var closed = false
    private var model: Classifier? = null
    private var idle: ScheduledFuture<*>? = null

    init {
        channel.setMethodCallHandler { call, result ->
            val method = call.method
            if (method !in setOf("install", "score", "release", "check", "remove")) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val texts = if (method == "score") {
                val items = call.arguments as? List<*>
                if (items == null || items.size !in 1..12 || items.any { it !is String || it.length > 2048 }) {
                    result.error("invalid_input", null, null)
                    return@setMethodCallHandler
                }
                items.filterIsInstance<String>()
            } else emptyList()
            tasks.execute {
                if (closed) {
                    ui.post { result.error("closed", null, null) }
                    return@execute
                }
                idle?.cancel(false)
                try {
                    val value: Any = when (method) {
                        "install" -> {
                            // Verify and exercise a separate session before the atomic replacement.
                            val replacement = Classifier(candidate)
                            try {
                                replacement.probe()
                                check(candidate.renameTo(active))
                            } catch (error: Throwable) {
                                replacement.close()
                                throw error
                            }
                            release()
                            model = replacement
                            true
                        }
                        "check" -> { loaded().probe(); true }
                        "score" -> loaded().score(texts)
                        "release" -> { release(); true }
                        "remove" -> {
                            release()
                            !active.exists() || active.delete()
                        }
                        else -> error("unsupported method")
                    }
                    if (model != null && !closed) {
                        idle = tasks.schedule({ release() }, 60, TimeUnit.SECONDS)
                    }
                    ui.post { result.success(value) }
                } catch (_: Throwable) {
                    // A missing native library / unsupported CPU also falls back to rules.
                    release()
                    ui.post { result.error("model_unavailable", null, null) }
                }
            }
        }
    }

    private fun loaded() = model ?: Classifier(active).also { model = it }

    private fun release() {
        model?.close()
        model = null
    }

    fun close() {
        channel.setMethodCallHandler(null)
        closed = true
        tasks.execute {
            idle?.cancel(false)
            release()
            tasks.shutdown()
        }
    }
}

/** v4 is a fixed, quantized 192-token binary classifier. The ZIP is never
 * extracted. Even a restored file is verified before the runtime reads it. */
private class Classifier(pack: File) {
    private val env: OrtEnvironment
    private val session: OrtSession
    private val tokenizer: YubaguWordPieceTokenizer

    init {
        check(pack.length() == 7509956L)
        val digest = MessageDigest.getInstance("SHA-256")
        pack.inputStream().buffered().use { stream ->
            val buf = ByteArray(32768)
            while (true) {
                val n = stream.read(buf)
                if (n < 0) break
                digest.update(buf, 0, n)
            }
        }
        val fingerprint = digest.digest().joinToString("") { "%02x".format(it) }
        check(fingerprint == "7bd9478c2fc6b47226a3f1bca0eb0c0d66cc341968801aa30a5633d6655b6498")
        val bytes = ZipFile(pack).use { zip ->
            val vocab = zip.getEntry("vocab.txt")
            val graph = zip.getEntry("model_int8.onnx")
            check(vocab.size == 130662L && graph.size == 10642105L)
            val lines = zip.getInputStream(vocab).bufferedReader(Charsets.UTF_8).use { it.readLines() }
            tokenizer = YubaguWordPieceTokenizer(lines)
            zip.getInputStream(graph).use { it.readBytes() }
        }
        env = OrtEnvironment.getEnvironment()
        session = OrtSession.SessionOptions().use { options ->
            options.setIntraOpNumThreads(1)
            options.setInterOpNumThreads(1)
            options.setOptimizationLevel(OrtSession.SessionOptions.OptLevel.ALL_OPT)
            env.createSession(bytes, options)
        }
    }

    fun probe() {
        val probs = score(listOf("大肥鱼太可爱了吧，冲！", "02:35 那个转场真帅啊，UP主辛苦了"))
        check(probs[0] > 0.65 && probs[1] < 0.35)
    }

    fun score(texts: List<String>): List<Double> {
        val raw = texts.map { tokenizer.tokenize(it) }
        val length = (raw.maxOf { it.size } + 2).coerceIn(4, 192)
        val size = texts.size * length
        val ids = LongArray(size) { tokenizer.padId }
        val mask = LongArray(size)
        for ((row, tokens) in raw.withIndex()) {
            val offset = row * length
            ids[offset] = tokenizer.clsId
            for (i in tokens.indices) ids[offset + 1 + i] = tokens[i]
            ids[offset + 1 + tokens.size] = tokenizer.sepId
            mask.fill(1L, offset, offset + tokens.size + 2)
        }
        val shape = longArrayOf(texts.size.toLong(), length.toLong())
        val feeds = HashMap<String, OnnxTensor>(3)
        fun feed(name: String, data: LongArray) {
            feeds[name] = OnnxTensor.createTensor(env, LongBuffer.wrap(data), shape)
        }
        try {
            feed("input_ids", ids)
            feed("attention_mask", mask)
            if ("token_type_ids" in session.inputNames) feed("token_type_ids", LongArray(size))
            return session.run(feeds).use { output ->
                val rows = output[0].value as Array<*>
                check(rows.size == texts.size)
                rows.map {
                    val logits = it as FloatArray
                    check(logits.size == 2 && logits.all { n -> n.isFinite() })
                    1.0 / (1.0 + exp(logits[0].toDouble() - logits[1].toDouble()))
                }
            }
        } finally {
            feeds.values.forEach { it.close() }
        }
    }

    fun close() { runCatching { session.close() } }
}
