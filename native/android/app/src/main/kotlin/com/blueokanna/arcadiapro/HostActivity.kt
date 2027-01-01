package com.blueokanna.arcadiapro

import android.app.AlertDialog
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.content.res.Configuration
import android.database.ContentObserver
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.Looper
import android.os.Trace
import android.provider.OpenableColumns
import android.provider.Settings
import android.text.InputType
import android.view.Choreographer
import android.view.InputDevice
import android.view.MotionEvent
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.WindowManager
import android.widget.EditText
import android.widget.FrameLayout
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
        private const val PICK_PROFILE = 1
        private const val SUBSCRIPTION_URL = 2
        private const val IMPORT_CLIPBOARD = 3
        private const val COPY_TEXT = 4
        private const val START_VPN = 5
        private const val STOP_VPN = 6
        private const val PICK_QR_IMAGE = 7
        private const val SCAN_QR = 8
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val renderThread = HandlerThread("arcadiapro-vulkan")
    private val documents = Executors.newSingleThreadExecutor()
    private val waking = AtomicBoolean(false)
    private var session = 0L
    private var active = false
    private var choosing = false
    private var failure: AlertDialog? = null
    private var subscription: AlertDialog? = null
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
    private val vpnConsent = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        if (result.resultCode == RESULT_OK && !isDestroyed) connectVpn()
    }
    private val qrScanner = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        choosing = false
        if (!isDestroyed && result.resultCode != RESULT_CANCELED) {
            nativeScanQr(session, result.data?.getStringExtra(QrScannerActivity.PAYLOAD))
            read()
        }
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
        CaptureService.onChange = ::requestPoll
        contentResolver.registerContentObserver(Settings.Global.getUriFor(Settings.Global.ANIMATOR_DURATION_SCALE), false, motionObserver)
        canvas.setActive(true)
        environment()
    }

    override fun onStop() {
        active = false
        CaptureService.onChange = null
        nativeInput(session, 3, 0f, 0f)
        canvas.setActive(false)
        mainHandler.removeCallbacks(poll)
        contentResolver.unregisterContentObserver(motionObserver)
        super.onStop()
    }

    override fun onDestroy() {
        CaptureService.disconnect(this)
        failure?.dismiss()
        subscription?.dismiss()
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
        if (failure != null || isFinishing || isDestroyed) return
        val locale = resources.configuration.locales[0]
        failure = AlertDialog.Builder(this)
            .setTitle(applicationInfo.loadLabel(packageManager))
            .setMessage(if (locale.language == "zh") zh else en)
            .setPositiveButton(android.R.string.ok) { _, _ -> finish() }
            .setOnCancelListener { finish() }
            .show()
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
        nativeVpnState(session, CaptureService.state.ordinal)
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

    private fun handleAction(action: Int) {
        if (choosing || !active) return
        when (action) {
            PICK_PROFILE -> pickProfile()
            PICK_QR_IMAGE -> pickProfile(imagesOnly = true)
            SCAN_QR -> {
                choosing = true
                qrScanner.launch(Intent(this, QrScannerActivity::class.java))
            }
            SUBSCRIPTION_URL -> promptSubscription()
            COPY_TEXT -> nativeTakeClipboard(session)?.let { text ->
                getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText("ArcadiaPro", text))
            }
            START_VPN -> {
                val consent = VpnService.prepare(this)
                if (consent == null) connectVpn() else vpnConsent.launch(consent)
            }
            STOP_VPN -> CaptureService.disconnect(this)
            IMPORT_CLIPBOARD -> {
                val clip = getSystemService(ClipboardManager::class.java)?.primaryClip
                val text = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text
                nativeImportClipboard(session, text?.toString().orEmpty())
                read()
            }
        }
    }

    private fun connectVpn() {
        val mtu = nativeVpnMtu(session)
        if (mtu != 0) CaptureService.connect(this, mtu)
    }

    private external fun nativeScanQr(handle: Long, text: String?)

    private fun promptSubscription() {
        if (subscription != null) return
        val chinese = resources.configuration.locales[0].language == "zh"
        val url = EditText(this).apply {
            hint = "https://"
            inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            isSingleLine = true
        }
        val padding = (24 * resources.displayMetrics.density).toInt()
        val content = FrameLayout(this).apply {
            setPadding(padding, 0, padding, 0)
            addView(url, FrameLayout.LayoutParams(-1, -2))
        }
        subscription = AlertDialog.Builder(this)
            .setTitle(if (chinese) "订阅网址" else "Subscription URL")
            .setView(content)
            .setNegativeButton(android.R.string.cancel, null)
            .setPositiveButton(if (chinese) "导入" else "Import") { _, _ ->
                nativeImportSubscription(session, url.text.toString())
                read()
            }
            .setOnDismissListener { subscription = null }
            .create().also { dialog ->
                url.requestFocus()
                dialog.window?.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
                dialog.show()
            }
    }

    private fun pickProfile(imagesOnly: Boolean = false) {
        choosing = true
        try {
            picker.launch(if (imagesOnly) arrayOf("image/png", "image/jpeg") else arrayOf("*/*"))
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
        val action = nativeInput(session, kind, x, y)
        if (kind == 2) read()
        canvas.invalidateCanvas(interactive = kind != 3)
        handleAction(action)
    }

    private inner class VulkanSurface(private val renderer: Handler) :
        SurfaceView(this@HostActivity), SurfaceHolder.Callback {
        private var mainHandle = 0L
        private var handle = 0L
        private var renderSurface: Surface? = null
        private var animationRate = 0f
        private var requestedRate = 0f
        private var renderWidth = 0
        private var renderHeight = 0
        private var scale = 1f
        private var insets = androidx.core.graphics.Insets.NONE
        private var rendering = false
        private var scheduled = false
        private var pointerId = MotionEvent.INVALID_POINTER_ID
        private val invalidating = AtomicBoolean(false)
        private val interacting = AtomicBoolean(false)
        private val semanticsChanged = AtomicBoolean(false)
        private val clearFrameRate = Runnable { requestFrameRate(0f) }
        private val semantics = CanvasAccessibility(this, { revision -> nativeSemantics(session, revision) }, { token ->
            val action = nativeAction(session, token)
            read()
            handleAction(action)
        }, { forward -> input(if (forward) 5 else 6) })

        private val frame = Choreographer.FrameCallback {
            scheduled = false
            if (rendering && handle != 0L) {
                val drawn = handle
                Trace.beginSection("ArcadiaPro Vulkan frame")
                val status = try {
                    nativeFrame(handle, renderWidth, renderHeight, scale, insets.left.toFloat(), insets.top.toFloat(),
                        insets.right.toFloat(), insets.bottom.toFloat())
                } finally { Trace.endSection() }
                if (status < 0) {
                    renderer.removeCallbacks(clearFrameRate)
                    requestFrameRate(0f)
                    mainHandler.post {
                        if (mainHandle == drawn) showFailure("Vulkan could not render this surface.", "Vulkan 无法绘制当前窗口。")
                    }
                } else {
                    val again = status and FRAME_AGAIN != 0
                    if (again) {
                        sustainFrameRate()
                        schedule()
                    }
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
                screen.supportedModes.filter {
                    it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight
                        && it.refreshRate <= 120.1f
                }.maxOfOrNull { it.refreshRate } ?: current.refreshRate
            } ?: 0f
            renderer.post { scale = density; animationRate = hz; schedule() }
        }

        fun setActive(active: Boolean) {
            configureSurface()
            renderer.post {
                rendering = active
                if (active) schedule() else {
                    unschedule()
                    renderer.removeCallbacks(clearFrameRate)
                    requestFrameRate(0f)
                }
            }
        }

        fun invalidateCanvas(interactive: Boolean = false) {
            if (interactive) interacting.set(true)
            if (invalidating.compareAndSet(false, true)) {
                renderer.post {
                    invalidating.set(false)
                    if (interacting.getAndSet(false) && rendering && handle != 0L) sustainFrameRate()
                    schedule()
                }
            }
        }

        private fun sustainFrameRate() {
            requestFrameRate(animationRate)
            renderer.removeCallbacks(clearFrameRate)
            // A gap between touch events can last several frames.
            renderer.postDelayed(clearFrameRate, 220L)
        }

        private fun schedule() {
            if (!rendering || scheduled || handle == 0L || renderWidth == 0 || renderHeight == 0) return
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
            resize(width.takeIf { it > 0 } ?: w, height.takeIf { it > 0 } ?: h)
        }

        override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
            super.onSizeChanged(w, h, oldw, oldh)
            resize(w, h)
        }

        private fun resize(width: Int, height: Int) {
            renderer.post { renderWidth = width; renderHeight = height; schedule() }
        }

        override fun surfaceDestroyed(holder: SurfaceHolder) = closeCanvas()

        fun closeCanvas() {
            if (mainHandle == 0L) return
            mainHandle = 0
            val removed = CountDownLatch(1)
            if (!renderer.post {
                try {
                    unschedule()
                    renderer.removeCallbacks(clearFrameRate)
                    nativeCloseCanvas(handle)
                    handle = 0
                    renderSurface = null
                    requestedRate = 0f
                    renderWidth = 0
                    renderHeight = 0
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
    private external fun nativeInput(app: Long, kind: Int, x: Float, y: Float): Int
    private external fun nativeSemantics(app: Long, revision: Long): String?
    private external fun nativeAction(app: Long, token: String): Int
    private external fun nativeTakeClipboard(app: Long): String?
    private external fun nativeVpnState(app: Long, state: Int)
    private external fun nativeVpnMtu(app: Long): Int
    private external fun nativeImportSubscription(app: Long, url: String)
    private external fun nativeImportClipboard(app: Long, text: String)
    private external fun nativeEnvironment(app: Long, dark: Boolean, reduced: Boolean, locale: String)
    private external fun nativeImport(app: Long, fd: Int, name: String)
    private external fun nativeOpenCanvas(app: Long, surface: Surface): Long
    private external fun nativeCloseCanvas(canvas: Long)
    private external fun nativeFrame(canvas: Long, width: Int, height: Int, scale: Float, left: Float, top: Float, right: Float, bottom: Float): Int
}
