package com.example.piliplus

import android.media.MediaCodecList
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

internal val tvTextureWorkaround: Boolean
    get() = Build.VERSION.SDK_INT == 36 && Build.BOARD.equals("raphael", ignoreCase = true) &&
        Build.HARDWARE == "qcom"

// MPV can still use software decoding. Missing or broken vendor lists are unknown.
internal class PowerMedia(engine: FlutterEngine) {
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "pilipower/media")
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var closed = false

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "codecSupport") return@setMethodCallHandler result.notImplemented()
            worker.execute {
                val answer = runCatching {
                    val types = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
                        .filterNot { it.isEncoder }.flatMap { it.supportedTypes.toList() }
                        .map { it.lowercase() }.toSet()
                    mapOf("AVC" to ("video/avc" in types), "HEVC" to ("video/hevc" in types),
                        "AV1" to ("video/av01" in types), "DVH1" to ("video/dolby-vision" in types))
                }.getOrNull()
                main.post { if (!closed) result.success(answer) }
            }
        }
    }

    fun close() {
        closed = true
        channel.setMethodCallHandler(null)
        worker.shutdownNow()
    }
}
