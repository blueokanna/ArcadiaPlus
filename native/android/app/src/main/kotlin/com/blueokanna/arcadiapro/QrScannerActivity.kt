package com.blueokanna.arcadiapro

import android.Manifest
import android.annotation.SuppressLint
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.ImageFormat
import android.hardware.camera2.CameraCaptureSession
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraDevice
import android.hardware.camera2.CameraManager
import android.hardware.camera2.CaptureRequest
import android.media.ImageReader
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.SystemClock
import android.util.Size
import android.view.Gravity
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import java.nio.ByteBuffer
import kotlin.math.abs
import kotlin.math.min

class QrScannerActivity : ComponentActivity(), SurfaceHolder.Callback {
    companion object {
        const val PAYLOAD = "qr_payload"
        init { System.loadLibrary("arcadia_native") }
    }

    private data class Camera(val id: String, val size: Size, val rotation: Int, val focus: Boolean)

    private val main = Handler(Looper.getMainLooper())
    private val decoder = HandlerThread("arcadiapro-qr")
    private lateinit var analyze: Handler
    private lateinit var preview: SurfaceView
    private lateinit var previewFrame: FrameLayout
    private var choice: Camera? = null
    private var camera: CameraDevice? = null
    private var capture: CameraCaptureSession? = null
    private var images: ImageReader? = null
    private var active = false
    private var opening = false
    private var requested = false
    private var generation = 0

    private val permission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) prepareCamera() else fail()
    }

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        requested = state?.getBoolean("camera_permission_requested") == true
        decoder.start()
        analyze = Handler(decoder.looper)
        val chinese = resources.configuration.locales[0].language == "zh"
        val heading = TextView(this).apply {
            text = if (chinese) "扫描二维码" else "Scan QR code"
            textSize = 22f
            layoutParams = LinearLayout.LayoutParams(0, -2, 1f)
        }
        val controls = LinearLayout(this).apply {
            val padding = (16 * resources.displayMetrics.density).toInt()
            setPadding(padding, 0, padding, 0)
            gravity = Gravity.CENTER_VERTICAL
            addView(heading)
            addView(Button(context).apply {
                setText(android.R.string.cancel)
                setOnClickListener { finish() }
            })
        }
        preview = SurfaceView(this).also { it.holder.addCallback(this) }
        previewFrame = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(preview, FrameLayout.LayoutParams(1, 1, Gravity.CENTER))
            addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> fitPreview() }
        }
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(controls)
            addView(previewFrame, LinearLayout.LayoutParams(-1, 0, 1f))
        }
        ViewCompat.setOnApplyWindowInsetsListener(content) { view, insets ->
            val safe = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            view.setPadding(safe.left, safe.top, safe.right, safe.bottom)
            insets
        }
        setContentView(content)
    }

    override fun onSaveInstanceState(out: Bundle) {
        super.onSaveInstanceState(out)
        out.putBoolean("camera_permission_requested", requested)
    }

    override fun onResume() {
        super.onResume()
        active = true
        if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            prepareCamera()
        } else if (!requested) {
            requested = true
            permission.launch(Manifest.permission.CAMERA)
        }
    }

    override fun onPause() {
        active = false
        closeCamera()
        super.onPause()
    }

    override fun onDestroy() {
        decoder.quitSafely()
        super.onDestroy()
    }

    private val cameras: CameraManager get() = requireNotNull(getSystemService(CameraManager::class.java))

    private fun prepareCamera() {
        if (!active || isFinishing) return
        if (choice == null) {
            val selected = runCatching { selectCamera() }.getOrNull()
            if (selected == null) {
                fail()
                return
            }
            choice = selected
            preview.holder.setFixedSize(selected.size.width, selected.size.height)
            fitPreview()
        }
        openCamera()
    }

    private fun selectCamera(): Camera? {
        val available = cameras.cameraIdList.map { id -> id to cameras.getCameraCharacteristics(id) }
        for ((id, spec) in available.sortedBy { (_, spec) ->
            spec.get(CameraCharacteristics.LENS_FACING) != CameraCharacteristics.LENS_FACING_BACK
        }) {
            val formats = spec.get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP) ?: continue
            val yuv = formats.getOutputSizes(ImageFormat.YUV_420_888)?.toSet() ?: continue
            val size = formats.getOutputSizes(SurfaceHolder::class.java)
                ?.filter { it in yuv && maxOf(it.width, it.height) <= 1280 }
                ?.minByOrNull { abs(it.width * it.height - 1280 * 720) } ?: continue
            val continuous = spec.get(CameraCharacteristics.CONTROL_AF_AVAILABLE_MODES)
                ?.contains(CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE) == true
            return Camera(id, size, spec.get(CameraCharacteristics.SENSOR_ORIENTATION) ?: 0, continuous)
        }
        return null
    }

    private fun fitPreview() {
        val selected = choice ?: return
        val rotation = when (preview.display?.rotation) {
            Surface.ROTATION_90 -> 90
            Surface.ROTATION_180 -> 180
            Surface.ROTATION_270 -> 270
            else -> 0
        }
        val sideways = (selected.rotation - rotation) % 180 != 0
        val width = if (sideways) selected.size.height else selected.size.width
        val height = if (sideways) selected.size.width else selected.size.height
        val scale = min(previewFrame.width.toFloat() / width, previewFrame.height.toFloat() / height)
        val layout = preview.layoutParams
        val fittedWidth = (width * scale).toInt().coerceAtLeast(1)
        val fittedHeight = (height * scale).toInt().coerceAtLeast(1)
        if (layout.width != fittedWidth || layout.height != fittedHeight) {
            layout.width = fittedWidth
            layout.height = fittedHeight
            preview.layoutParams = layout
        }
    }

    @SuppressLint("MissingPermission")
    private fun openCamera() {
        val selected = choice ?: return
        val holder = preview.holder
        if (!active || opening || camera != null || isFinishing || !holder.surface.isValid ||
            holder.surfaceFrame.width() != selected.size.width || holder.surfaceFrame.height() != selected.size.height
        ) return
        val attempt = ++generation
        opening = true
        try {
            cameras.openCamera(selected.id, object : CameraDevice.StateCallback() {
                override fun onOpened(device: CameraDevice) {
                    if (attempt != generation || !active) {
                        device.close()
                        return
                    }
                    opening = false
                    camera = device
                    startPreview(device, selected, attempt)
                }
                override fun onDisconnected(device: CameraDevice) = onError(device, 0)
                override fun onError(device: CameraDevice, error: Int) {
                    device.close()
                    if (attempt == generation) fail()
                }
            }, main)
        } catch (_: Exception) {
            fail()
        }
    }

    @Suppress("DEPRECATION") // Use the Surface-list overload on Android 7 and 8.
    private fun startPreview(device: CameraDevice, selected: Camera, attempt: Int) {
        try {
            val reader = ImageReader.newInstance(selected.size.width, selected.size.height, ImageFormat.YUV_420_888, 2)
            images = reader
            var lastScan = 0L
            reader.setOnImageAvailableListener({ source ->
                source.acquireLatestImage()?.use { image ->
                    val now = SystemClock.elapsedRealtime()
                    if (now - lastScan < 125) return@use
                    lastScan = now
                    val luma = image.planes[0]
                    if (luma.pixelStride == 1) {
                        val text = decodeLuma(luma.buffer.slice(), image.width, image.height, luma.rowStride)
                        if (text != null) main.post {
                            if (attempt == generation && !isFinishing) {
                                setResult(RESULT_OK, Intent().putExtra(PAYLOAD, text))
                                closeCamera()
                                finish()
                            }
                        }
                    }
                }
            }, analyze)
            val targets = listOf(preview.holder.surface, reader.surface)
            val request = device.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW).apply {
                targets.forEach(::addTarget)
                if (selected.focus) set(CaptureRequest.CONTROL_AF_MODE, CaptureRequest.CONTROL_AF_MODE_CONTINUOUS_PICTURE)
            }.build()
            device.createCaptureSession(targets, object : CameraCaptureSession.StateCallback() {
                override fun onConfigured(session: CameraCaptureSession) {
                    if (attempt != generation) {
                        session.close()
                        return
                    }
                    capture = session
                    try {
                        session.setRepeatingRequest(request, null, main)
                    } catch (_: Exception) {
                        fail()
                    }
                }
                override fun onConfigureFailed(session: CameraCaptureSession) {
                    session.close()
                    if (attempt == generation) fail()
                }
            }, main)
        } catch (_: Exception) {
            fail()
        }
    }

    private fun closeCamera() {
        generation++
        opening = false
        capture?.close()
        capture = null
        camera?.close()
        camera = null
        images?.let { reader ->
            reader.setOnImageAvailableListener(null, null)
            analyze.post { reader.close() }
        }
        images = null
    }

    private fun fail() {
        if (isFinishing) return
        setResult(RESULT_FIRST_USER)
        closeCamera()
        finish()
    }

    override fun surfaceCreated(holder: SurfaceHolder) = Unit
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = openCamera()
    override fun surfaceDestroyed(holder: SurfaceHolder) = closeCamera()

    private external fun decodeLuma(buffer: ByteBuffer, width: Int, height: Int, stride: Int): String?
}
