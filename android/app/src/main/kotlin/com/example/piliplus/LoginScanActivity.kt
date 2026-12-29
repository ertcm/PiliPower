package com.example.piliplus

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.graphics.SurfaceTexture
import android.graphics.drawable.GradientDrawable
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.hardware.display.DisplayManager
import android.media.ImageReader
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.SystemClock
import android.view.Gravity
import android.view.Surface
import android.view.TextureView
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView

/** Non-exported camera surface. No browser or Intent is ever launched from QR text. */
class LoginScanActivity : Activity(), TextureView.SurfaceTextureListener {
    private lateinit var preview: TextureView
    private val worker = HandlerThread("login-image")
    private lateinit var decoder: Handler
    private var resumed = false
    private var picking = false
    private var pendingPermission = false
    private var opening = false
    private var camera: CameraDevice? = null
    private var session: CameraCaptureSession? = null
    private var reader: ImageReader? = null
    private var output: Surface? = null
    private var geometry: ScanGeometry? = null
    private val displays by lazy { getSystemService(DisplayManager::class.java) }
    private val rotationListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(id: Int) = Unit
        override fun onDisplayRemoved(id: Int) = Unit
        override fun onDisplayChanged(id: Int) {
            if (preview.display?.displayId == id) updatePreview()
        }
    }
    @Volatile private var generation = 0
    private val density by lazy { resources.displayMetrics.density }
    private fun dp(value: Int) = (value * density).toInt()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        worker.start()
        decoder = Handler(worker.looper)
        val gallery = intent.getBooleanExtra("gallery", false)
        picking = savedInstanceState?.getBoolean("picking") ?: false
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.BLACK)
            setPadding(dp(24), dp(54), dp(24), dp(38))
        }
        fun title(value: String, size: Float) = TextView(this).apply {
            text = value
            textSize = size
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            setPadding(0, dp(10), 0, dp(10))
        }
        layout.addView(title(if (gallery) "正在识别登录二维码" else "扫一扫", 21f))
        preview = TextureView(this).apply { surfaceTextureListener = this@LoginScanActivity }
        if (!gallery) {
            // Measure a square before attaching the texture. Resizing it after
            // setDefaultBufferSize can replace the selected camera buffer size.
            val holder = object : FrameLayout(this) {
                override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
                    val side = minOf(MeasureSpec.getSize(widthMeasureSpec), MeasureSpec.getSize(heightMeasureSpec))
                    val exact = MeasureSpec.makeMeasureSpec(side, MeasureSpec.EXACTLY)
                    super.onMeasure(exact, exact)
                }
            }.apply {
                addView(preview, FrameLayout.LayoutParams(-1, -1, Gravity.CENTER))
                addView(View(context).apply {
                    background = GradientDrawable().apply {
                        setStroke(dp(2), Color.WHITE)
                        cornerRadius = dp(12).toFloat()
                    }
                }, FrameLayout.LayoutParams(-1, -1))
            }
            val box = FrameLayout(this)
            box.addView(holder, FrameLayout.LayoutParams(-2, -2, Gravity.CENTER))
            layout.addView(box, LinearLayout.LayoutParams(-1, 0, 1f))
            layout.addView(title("将自己设备上的哔哩哔哩登录码放入框内", 15f))
        }
        val actions = LinearLayout(this).apply { gravity = Gravity.CENTER }
        actions.addView(Button(this).apply { text = "取消"; setOnClickListener { finish() } })
        if (!gallery) actions.addView(Button(this).apply {
            text = "从相册识别"
            setOnClickListener { pickImage() }
        })
        layout.addView(actions)
        setContentView(layout)
        if (gallery && !picking) pickImage()
        if (!gallery && !picking && checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            pendingPermission = true
            requestPermissions(arrayOf(Manifest.permission.CAMERA), 1)
        }
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean("picking", picking)
    }

    private fun pickImage() {
        if (picking) return
        picking = true
        closeCamera()
        try {
            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                type = "image/*"
                addCategory(Intent.CATEGORY_OPENABLE)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }, 2)
        } catch (_: Exception) {
            complete(error = "image")
        }
    }

    @Deprecated("Framework picker callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 2) return
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            finish()
            return
        }
        decoder.post {
            val result = try { LoginQrDecoder.image(contentResolver, uri) } catch (_: Exception) { null }
            runOnUiThread {
                if (result == null) complete(error = "image") else complete(text = result)
            }
        }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, permissions, grants)
        if (code != 1) return
        pendingPermission = false
        if (grants.firstOrNull() != PackageManager.PERMISSION_GRANTED) complete(error = "permission")
        else startCamera()
    }

    private fun complete(text: String? = null, error: String? = null) {
        if (isFinishing || isDestroyed) return
        setResult(RESULT_OK, Intent().putExtra("text", text).putExtra("error", error))
        finish()
    }

    override fun onResume() {
        super.onResume()
        resumed = true
        displays.registerDisplayListener(rotationListener, null)
        startCamera()
    }

    private fun updatePreview() {
        val turns = preview.display?.rotation ?: Surface.ROTATION_0
        val fit = geometry?.transform(preview.width, preview.height, turns) ?: return
        val cx = preview.width / 2f
        val cy = preview.height / 2f
        preview.setTransform(Matrix().apply {
            setScale(fit.scaleX, fit.scaleY, cx, cy)
            postRotate(fit.rotateDegrees, cx, cy)
        })
    }

    @SuppressLint("MissingPermission")
    private fun startCamera() {
        if (!resumed || !preview.isAvailable || picking || pendingPermission || opening ||
            camera != null || isFinishing || isDestroyed) return
        if (checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            complete(error = "permission")
            return
        }
        val manager = getSystemService(CameraManager::class.java)
        val epoch = ++generation
        try {
            val ids = manager.cameraIdList
            val id = ids.firstOrNull {
                manager.getCameraCharacteristics(it).get(CameraCharacteristics.LENS_FACING) ==
                    CameraCharacteristics.LENS_FACING_BACK
            } ?: ids.first()
            val caps = manager.getCameraCharacteristics(id)
            val formats = checkNotNull(caps.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP))
            val previews = formats.getOutputSizes(SurfaceTexture::class.java).toSet()
            val size = formats.getOutputSizes(ImageFormat.YUV_420_888).filter {
                it in previews && it.width <= 1920 && it.height <= 1280
            }.minByOrNull { kotlin.math.abs(it.width - 1280) + kotlin.math.abs(it.height - 720) }
                ?: throw IllegalStateException()
            val texture = checkNotNull(preview.surfaceTexture)
            texture.setDefaultBufferSize(size.width, size.height)
            geometry = ScanGeometry(size.width, size.height, caps.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0)
            updatePreview()
            val surface = Surface(texture).also { output = it }
            val source = ImageReader.newInstance(size.width, size.height, ImageFormat.YUV_420_888, 2)
            reader = source
            var lastFrame = 0L
            source.setOnImageAvailableListener({ r ->
                try {
                    r.acquireLatestImage()?.use { image ->
                        val now = SystemClock.elapsedRealtime()
                        if (epoch != generation || now - lastFrame < 160) return@use
                        lastFrame = now
                        val qr = LoginQrDecoder.frame(image) ?: return@use
                        runOnUiThread {
                            if (epoch == generation && resumed) complete(text = qr)
                        }
                    }
                } catch (_: Exception) {
                    // A surface can disappear during frame acquisition.
                }
            }, decoder)
            opening = true
            manager.openCamera(id, object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    if (epoch != generation || !resumed) {
                        device.close()
                        return
                    }
                    opening = false
                    camera = device
                    try {
                        val targets = listOf(surface, source.surface)
                        val capture = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                            for (target in targets) addTarget(target)
                            val modes = caps.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)
                            val autoFocus = CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE
                            if (modes?.contains(autoFocus) == true) set(CaptureRequest.CONTROL_AF_MODE, autoFocus)
                        }.build()
                        device.createCaptureSession(targets, object : CameraCaptureSession.StateCallback() {
                            override fun onConfigured(value: CameraCaptureSession) {
                                if (epoch != generation || !resumed) {
                                    value.close()
                                    return
                                }
                                session = value
                                try {
                                    value.setRepeatingRequest(capture, null, null)
                                    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                                } catch (_: Exception) { complete(error = "camera") }
                            }
                            override fun onConfigureFailed(value: CameraCaptureSession) {
                                if (epoch == generation) complete(error = "camera")
                            }
                        }, null)
                    } catch (_: Exception) { complete(error = "camera") }
                }

                override fun onDisconnected(device: CameraDevice) {
                    device.close()
                    if (epoch == generation) complete(error = "camera")
                }

                override fun onError(device: CameraDevice, error: Int) = onDisconnected(device)
            }, null)
        } catch (_: Exception) {
            complete(error = "camera")
        }
    }

    private fun closeCamera() {
        generation++
        opening = false
        geometry = null
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        session?.close()
        session = null
        camera?.close()
        camera = null
        reader?.close()
        reader = null
        output?.release()
        output = null
    }

    override fun onPause() {
        resumed = false
        displays.unregisterDisplayListener(rotationListener)
        closeCamera()
        super.onPause()
    }

    override fun onDestroy() {
        closeCamera()
        worker.quitSafely()
        super.onDestroy()
    }

    override fun onSurfaceTextureAvailable(texture: SurfaceTexture, width: Int, height: Int) = startCamera()
    override fun onSurfaceTextureSizeChanged(texture: SurfaceTexture, width: Int, height: Int) {
        val stream = geometry ?: return
        texture.setDefaultBufferSize(stream.width, stream.height)
        updatePreview()
    }
    override fun onSurfaceTextureUpdated(texture: SurfaceTexture) = Unit
    override fun onSurfaceTextureDestroyed(texture: SurfaceTexture): Boolean {
        closeCamera()
        return true
    }
}
