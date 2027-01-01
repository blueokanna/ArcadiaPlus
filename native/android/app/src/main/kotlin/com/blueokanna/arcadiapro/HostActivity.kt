package com.blueokanna.arcadiapro

import android.app.AlertDialog
import android.content.ActivityNotFoundException
import android.content.res.Configuration
import android.database.ContentObserver
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.Trace
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.Choreographer
import android.view.InputDevice
import android.view.MotionEvent
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import androidx.activity.ComponentActivity
import androidx.activity.OnBackPressedCallback
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

class HostActivity : ComponentActivity() {
    companion object {
        init { System.loadLibrary("arcadia_native") }
        private const val FRAME_AGAIN = 1
        private const val FRAME_SEMANTICS = 2
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val renderThread = HandlerThread("arcadiapro-vulkan")
    private val documents = Executors.newSingleThreadExecutor()
    private val waking = AtomicBoolean(false)
    private var session = 0L
    private var active = false
    private var choosing = false
    private var failure = false
    private var barDark: Boolean? = null
    private lateinit var canvas: VulkanSurface
    private val poll = Runnable { read() }
    private val motionObserver = object : ContentObserver(mainHandler) {
        override fun onChange(selfChange: Boolean) = environment()
    }
    private val picker = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        choosing = false
        if (uri != null && !isDestroyed) open(uri)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        renderThread.start()
        session = nativeOpen(filesDir.absolutePath)
        canvas = VulkanSurface(Handler(renderThread.looper))
        setContentView(canvas)
        onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
            override fun handleOnBackPressed() {
                if (nativeBack(session)) {
                    read()
                } else {
                    isEnabled = false
                    onBackPressedDispatcher.onBackPressed()
                    isEnabled = true
                }
            }
        })
        if (session == 0L) showFailure("The application engine could not start.", "无法启动应用内核。")
    }

    override fun onStart() {
        super.onStart()
        active = true
        contentResolver.registerContentObserver(Settings.Global.getUriFor(Settings.Global.ANIMATOR_DURATION_SCALE), false, motionObserver)
        canvas.setActive(true)
        environment()
    }

    override fun onStop() {
        active = false
        nativeInput(session, 3, 0f, 0f)
        canvas.setActive(false)
        mainHandler.removeCallbacks(poll)
        contentResolver.unregisterContentObserver(motionObserver)
        super.onStop()
    }

    override fun onDestroy() {
        canvas.closeCanvas()
        documents.shutdown()
        val handle = session
        session = 0
        nativeClose(handle)
        renderThread.quitSafely()
        super.onDestroy()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        canvas.configureSurface()
        environment()
    }

    @Suppress("unused") // Called by the Rust worker through JNI.
    fun requestPoll() {
        if (waking.compareAndSet(false, true)) {
            mainHandler.post {
                waking.set(false)
                read()
            }
        }
    }

    private fun showFailure(en: String, zh: String) {
        if (failure || isFinishing || isDestroyed) return
        failure = true
        val locale = resources.configuration.locales[0]
        AlertDialog.Builder(this).setTitle(applicationInfo.loadLabel(packageManager))
            .setMessage(if (locale.language == "zh") zh else en)
            .setPositiveButton(android.R.string.ok) { _, _ -> finish() }
            .setOnCancelListener { finish() }.show()
    }

    private fun environment() {
        if (session == 0L) return
        val config = resources.configuration
        val dark = config.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        val reduced = Settings.Global.getFloat(contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f
        nativeEnvironment(session, dark, reduced, config.locales[0].toLanguageTag())
        read()
    }

    private fun read() {
        if (!active || session == 0L) return
        mainHandler.removeCallbacks(poll)
        val delay = nativePoll(session)
        val dark = nativeDark(session)
        if (barDark != dark) {
            barDark = dark
            val controller = WindowCompat.getInsetsController(window, window.decorView)
            controller.isAppearanceLightStatusBars = !dark
            controller.isAppearanceLightNavigationBars = !dark
        }
        canvas.invalidateCanvas()
        if (delay >= 0) mainHandler.postDelayed(poll, delay.toLong())
    }

    private fun pick(choose: Boolean) {
        if (!choose || choosing || !active) return
        choosing = true
        try {
            picker.launch(arrayOf("*/*"))
        } catch (_: ActivityNotFoundException) {
            choosing = false
            nativeImport(session, -1, "")
            read()
        }
    }

    private fun open(uri: Uri) {
        documents.execute {
            val name = runCatching {
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                    if (cursor.moveToFirst()) cursor.getString(0) else null
                }
            }.getOrNull() ?: uri.lastPathSegment.orEmpty()
            val fd = runCatching { contentResolver.openFileDescriptor(uri, "r")?.use { it.detachFd() } }.getOrNull() ?: -1
            mainHandler.post {
                nativeImport(session, fd, name)
                read()
            }
        }
    }

    private fun input(kind: Int, x: Float = 0f, y: Float = 0f) {
        val choose = nativeInput(session, kind, x, y)
        if (kind == 2) read() else canvas.invalidateCanvas()
        pick(choose)
    }

    private inner class VulkanSurface(private val renderer: Handler) :
        SurfaceView(this@HostActivity), SurfaceHolder.Callback {
        private var mainHandle = 0L
        private var handle = 0L
        private var renderSurface: Surface? = null
        private var animationRate = 0f
        private var requestedRate = 0f
        private var width = 0
        private var height = 0
        private var scale = 1f
        private var insets = androidx.core.graphics.Insets.NONE
        private var rendering = false
        private var scheduled = false
        private var pointerId = MotionEvent.INVALID_POINTER_ID
        private val invalidating = AtomicBoolean(false)
        private val semanticsChanged = AtomicBoolean(false)
        private val semantics = CanvasAccessibility(this, { nativeSemantics(session) }, { token ->
            val choose = nativeAction(session, token)
            read()
            pick(choose)
        }, { forward -> input(if (forward) 5 else 6) })

        private val frame = Choreographer.FrameCallback {
            scheduled = false
            if (rendering && handle != 0L) {
                val drawn = handle
                Trace.beginSection("ArcadiaPro Vulkan frame")
                val status = try {
                    nativeFrame(handle, width, height, scale, insets.left.toFloat(), insets.top.toFloat(),
                        insets.right.toFloat(), insets.bottom.toFloat())
                } finally { Trace.endSection() }
                if (status < 0) {
                    requestFrameRate(0f)
                    mainHandler.post {
                        if (mainHandle == drawn) showFailure("Vulkan could not render this surface.", "Vulkan 无法绘制当前窗口。")
                    }
                } else {
                    val again = status and FRAME_AGAIN != 0
                    requestFrameRate(if (again) animationRate else 0f)
                    if (again) schedule()
                    if (status and FRAME_SEMANTICS != 0 && semantics.enabled && semanticsChanged.compareAndSet(false, true)) {
                        mainHandler.post {
                            semanticsChanged.set(false)
                            if (mainHandle == drawn && active) semantics.changed()
                        }
                    }
                }
            }
        }

        init {
            holder.addCallback(this)
            isFocusable = true
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_YES
            ViewCompat.setOnApplyWindowInsetsListener(this) { _, windowInsets ->
                val safe = windowInsets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
                renderer.post { insets = safe; schedule() }
                windowInsets
            }
        }

        override fun getAccessibilityNodeProvider() = semantics
        override fun dispatchHoverEvent(event: MotionEvent) = semantics.hover(event) || super.dispatchHoverEvent(event)

        override fun onTouchEvent(event: MotionEvent): Boolean {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    pointerId = event.getPointerId(0)
                    input(0, event.x, event.y)
                }
                MotionEvent.ACTION_MOVE -> {
                    val index = event.findPointerIndex(pointerId)
                    if (index >= 0) input(1, event.getX(index), event.getY(index))
                }
                MotionEvent.ACTION_UP -> {
                    if (pointerId != MotionEvent.INVALID_POINTER_ID) input(2, event.x, event.y)
                    pointerId = MotionEvent.INVALID_POINTER_ID
                }
                MotionEvent.ACTION_CANCEL, MotionEvent.ACTION_POINTER_DOWN -> {
                    input(3)
                    pointerId = MotionEvent.INVALID_POINTER_ID
                }
            }
            return true
        }

        override fun onGenericMotionEvent(event: MotionEvent): Boolean {
            if (event.actionMasked == MotionEvent.ACTION_SCROLL && event.isFromSource(InputDevice.SOURCE_CLASS_POINTER)) {
                input(4, y = -event.getAxisValue(MotionEvent.AXIS_VSCROLL) * 44f * resources.displayMetrics.density)
                return true
            }
            return super.onGenericMotionEvent(event)
        }

        fun configureSurface() {
            val density = resources.displayMetrics.density
            val hz = display?.let { screen ->
                val current = screen.mode
                screen.supportedModes.filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
                    .maxOfOrNull { it.refreshRate } ?: current.refreshRate
            } ?: 0f
            renderer.post { scale = density; animationRate = hz; schedule() }
        }

        fun setActive(active: Boolean) {
            configureSurface()
            renderer.post {
                rendering = active
                if (active) schedule() else {
                    unschedule()
                    requestFrameRate(0f)
                }
            }
        }

        fun invalidateCanvas() {
            if (invalidating.compareAndSet(false, true)) {
                renderer.post { invalidating.set(false); schedule() }
            }
        }

        private fun schedule() {
            if (!rendering || scheduled || handle == 0L || width == 0 || height == 0) return
            scheduled = true
            Choreographer.getInstance().postFrameCallback(frame)
        }

        private fun unschedule() {
            if (!scheduled) return
            Choreographer.getInstance().removeFrameCallback(frame)
            scheduled = false
        }

        private fun requestFrameRate(rate: Float) {
            if (Build.VERSION.SDK_INT < 30 || requestedRate == rate) return
            val surface = renderSurface?.takeIf { it.isValid } ?: return
            runCatching { surface.setFrameRate(rate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT) }
                .onSuccess { requestedRate = rate }
        }

        override fun surfaceCreated(holder: SurfaceHolder) {
            val surface = holder.surface
            val opened = nativeOpenCanvas(session, surface)
            mainHandle = opened
            if (opened == 0L) {
                if (session != 0L) showFailure("Vulkan could not open this surface.", "Vulkan 无法打开当前窗口。")
                return
            }
            renderer.post { handle = opened; renderSurface = surface }
            configureSurface()
        }

        override fun surfaceChanged(holder: SurfaceHolder, format: Int, w: Int, h: Int) {
            renderer.post { width = w; height = h; schedule() }
        }

        override fun surfaceDestroyed(holder: SurfaceHolder) = closeCanvas()

        fun closeCanvas() {
            if (mainHandle == 0L) return
            mainHandle = 0
            val removed = CountDownLatch(1)
            if (!renderer.post {
                try {
                    unschedule()
                    nativeCloseCanvas(handle)
                    handle = 0
                    renderSurface = null
                    requestedRate = 0f
                    width = 0
                    height = 0
                } finally {
                    removed.countDown()
                }
            }) return
            var interrupted = false
            while (true) {
                try { removed.await(); break } catch (_: InterruptedException) { interrupted = true }
            }
            if (interrupted) Thread.currentThread().interrupt()
        }
    }

    private external fun nativeOpen(path: String): Long
    private external fun nativeClose(app: Long)
    private external fun nativePoll(app: Long): Int
    private external fun nativeDark(app: Long): Boolean
    private external fun nativeBack(app: Long): Boolean
    private external fun nativeInput(app: Long, kind: Int, x: Float, y: Float): Boolean
    private external fun nativeSemantics(app: Long): String?
    private external fun nativeAction(app: Long, token: String): Boolean
    private external fun nativeEnvironment(app: Long, dark: Boolean, reduced: Boolean, locale: String)
    private external fun nativeImport(app: Long, fd: Int, name: String)
    private external fun nativeOpenCanvas(app: Long, surface: Surface): Long
    private external fun nativeCloseCanvas(canvas: Long)
    private external fun nativeFrame(canvas: Long, width: Int, height: Int, scale: Float, left: Float, top: Float, right: Float, bottom: Float): Int
}
