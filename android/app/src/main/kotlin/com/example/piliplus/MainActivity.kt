package com.example.piliplus

import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.view.WindowManager.LayoutParams
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : AudioServiceActivity() {
    private var danmaku: TvDanmaku? = null
    private var media: PowerMedia? = null
    private var resumed = false

    // Keep Flutter's normal surface. On raphael, wrapping the whole Activity
    // in a TextureView caused a vendor Vulkan crash when resuming. Only the
    // danmaku layer needs the single-texture workaround (TvDmOverlay).

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        danmaku = TvDanmaku(this, flutterEngine)
        media = PowerMedia(flutterEngine)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        danmaku?.close()
        danmaku = null
        media?.close()
        media = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        if (BuildConfig.TV_DM_TRACE) TvDmTrace.start(this)
        danmaku?.foreground(true)
    }

    override fun onPause() {
        resumed = false
        danmaku?.foreground(Build.VERSION.SDK_INT >= 26 && isInPictureInPictureMode)
        super.onPause()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (AndroidHelper.isFoldable) {
            AndroidHelper.ToDart.onConfigurationChanged?.run()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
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
