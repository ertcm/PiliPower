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
                val answer = runCatching { codecSupport() }.getOrNull()
                main.post { if (!closed) result.success(answer) }
            }
        }
    }

    // A platform MIME match can be software-only. libmpv still supports that
    // stream, but its MediaCodec path must not be probed in automatic mode.
    private fun codecSupport(): Map<String, Boolean> {
        val decoders = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .filterNot { it.isEncoder }
        val answer = mutableMapOf<String, Boolean>()
        for ((name, mime) in mapOf(
            "AVC" to "video/avc", "HEVC" to "video/hevc",
            "AV1" to "video/av01", "DVH1" to "video/dolby-vision",
        )) {
            val matches = decoders.filter { codec ->
                codec.supportedTypes.any { it.equals(mime, ignoreCase = true) }
            }
            answer[name] = matches.isNotEmpty()
            // If a vendor reports ambiguous flags, let mpv decide. On older
            // devices only treat well-known Android software codecs as such.
            val hardware = matches.map { info ->
                if (Build.VERSION.SDK_INT >= 29) {
                    when {
                        info.isHardwareAccelerated -> true
                        info.isSoftwareOnly -> false
                        else -> null
                    }
                } else {
                    val id = info.name.lowercase()
                    if (id.startsWith("omx.google.") || id.startsWith("c2.android.")) false else null
                }
            }
            when {
                true in hardware -> answer["$name.hw"] = true
                hardware.all { it == false } -> answer["$name.hw"] = false
            }
        }
        return answer
    }

    fun close() {
        closed = true
        channel.setMethodCallHandler(null)
        worker.shutdownNow()
    }
}
