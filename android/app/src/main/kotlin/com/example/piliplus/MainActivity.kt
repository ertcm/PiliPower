package com.example.piliplus

import android.content.Intent
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.view.WindowManager.LayoutParams
import com.example.piliplus.yubagu.ReplyInference
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private var danmaku: TvDanmaku? = null
    private var media: PowerMedia? = null
    private var replyInference: ReplyInference? = null
    private var cardShare: PowerCardShare? = null
    private var scanChannel: MethodChannel? = null
    private var scanResult: MethodChannel.Result? = null
    private var alertChannel: MethodChannel? = null
    private var resumed = false
    private val resumeAlerts = Runnable {
        if (resumed && !isFinishing && !isDestroyed) {
            runCatching { PowerAlerts(applicationContext).catchUp() }
        }
    }

    // Keep Flutter's normal surface. On raphael, wrapping the whole Activity
    // in a TextureView caused a vendor Vulkan crash when resuming. Only the
    // danmaku layer needs the single-texture workaround (TvDmOverlay).

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        danmaku = TvDanmaku(this, flutterEngine)
        media = PowerMedia(flutterEngine)
        cardShare = PowerCardShare(this, flutterEngine)
        replyInference = ReplyInference(applicationContext, flutterEngine)
        alertChannel = PowerAlerts(applicationContext).bind(this, flutterEngine)
        scanChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pilipower/scan").also {
            it.setMethodCallHandler { call, result ->
                if (call.method != "image" && call.method != "camera") {
                    result.notImplemented()
                } else if (scanResult != null) {
                    result.error("busy", null, null)
                } else {
                    scanResult = result
                    try {
                        startActivityForResult(Intent(this, LoginScanActivity::class.java)
                            .putExtra("gallery", call.method == "image"), 27271)
                    } catch (_: Exception) {
                        scanResult = null
                        result.error("camera", null, null)
                    }
                }
            }
        }
    }

    @Deprecated("Framework scanner callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != 27271) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val reply = scanResult ?: return
        scanResult = null
        val error = data?.getStringExtra("error")
        when {
            resultCode != RESULT_OK -> reply.success(null)
            error != null -> reply.error(error, null, null)
            else -> reply.success(data?.getStringExtra("text"))
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        alertChannel?.setMethodCallHandler(null)
        alertChannel = null
        scanChannel?.setMethodCallHandler(null)
        scanChannel = null
        scanResult?.success(null)
        scanResult = null
        danmaku?.close()
        danmaku = null
        replyInference?.close()
        replyInference = null
        cardShare?.close()
        cardShare = null
        media?.close()
        media = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        PowerAlerts.foreground = true
        alertChannel?.invokeMethod("ready",null)
        resumed = true
        // Defer background work until after the first frame and unlock.
        window.decorView.postDelayed(resumeAlerts, 2500L)
        if (BuildConfig.TV_DM_TRACE) TvDmTrace.start(this)
        danmaku?.foreground(true)
    }

    override fun onPause() {
        resumed = false
        window.decorView.removeCallbacks(resumeAlerts)
        danmaku?.foreground(Build.VERSION.SDK_INT >= 26 && isInPictureInPictureMode)
        PowerAlerts.foreground = false
        super.onPause()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (AndroidHelper.isFoldable) {
            AndroidHelper.ToDart.onConfigurationChanged?.run()
        }
    }

    override fun onNewIntent(intent: Intent) {
        AlertLedger(this).record(intent)
        super.onNewIntent(intent)
        alertChannel?.invokeMethod("ready",null)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        AlertLedger(this).record(intent)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes.layoutInDisplayCutoutMode =
                LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        AndroidHelper.ToDart.onUserLeaveHint?.run()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration?) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        AndroidHelper.isPipMode = isInPictureInPictureMode
        danmaku?.foreground(resumed || isInPictureInPictureMode)
    }
}
