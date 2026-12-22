package com.blueokanna.arcadiaplus

import android.content.Context
import android.content.Intent
import android.net.IpPrefix
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import android.util.Log
import android.widget.Toast
import androidx.core.content.ContextCompat
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class ArcadiaPlusVpnService : VpnService() {

    // JNI methods for Rust bridge
    private external fun nativeInitRustBridge(): Boolean
    private external fun nativeClearRustBridge()
    private external fun nativeSaveSession(path: String): Boolean
    private external fun nativeRestoreSession(path: String): Boolean
    private external fun nativeResumePackets(fd: Int): Boolean
    private external fun nativeForgetSession()
    private external fun nativeTrafficTotals(): LongArray?

    companion object {
        private const val TAG = "ArcadiaPlusVpnService"
        private const val SESSION_PREFS = "vpn_session"
        const val ACTION_START = "com.blueokanna.arcadiaplus.START_VPN"
        private const val ACTION_QUICK_START = "com.blueokanna.arcadiaplus.QUICK_START"
        private const val ACTION_RESUME = "com.blueokanna.arcadiaplus.RESUME_VPN"
        const val ACTION_STOP = "com.blueokanna.arcadiaplus.STOP_VPN"
        const val NOTIFICATION_CHANNEL_ID = "arcadiaplus_vpn"
        const val NOTIFICATION_ID = 1

        private val _isRunning = AtomicBoolean(false)
        @Volatile var connected = false
            private set
        private val quickRequested = AtomicBoolean(false)
        private val stopRequested = AtomicBoolean(false)
        val transitioning: Boolean get() = quickRequested.get() || stopRequested.get() || _isStarting.get() || (isRunning && !connected)

        fun quickStart(context: Context) {
            if (connected || RootBackend.hasResources() != false || !quickRequested.compareAndSet(false, true)) return
            try {
                ContextCompat.startForegroundService(context,
                    Intent(context, ArcadiaPlusVpnService::class.java).setAction(ACTION_QUICK_START))
            } catch (error: RuntimeException) {
                quickRequested.set(false)
                Log.e(TAG, "Could not start VPN from tile", error)
                Toast.makeText(context, R.string.vpn_start_failed, Toast.LENGTH_SHORT).show()
            }
        }

        fun quickStop(context: Context) {
            if (!connected || !stopRequested.compareAndSet(false, true)) return
            try {
                context.startService(Intent(context, ArcadiaPlusVpnService::class.java).setAction(ACTION_STOP))
            } catch (error: RuntimeException) {
                stopRequested.set(false)
                Log.e(TAG, "Could not stop VPN from tile", error)
            }
        }
        val isRunning: Boolean
            get() = _isRunning.get()

        @Volatile private var _proxyMode = ProxyMode.RULE
        val proxyMode: ProxyMode
            get() = _proxyMode

        @Volatile private var _captureLan = true
        val captureLan: Boolean
            get() = _captureLan
        @Volatile private var _protectDns = false
        @Volatile private var interceptDns = true
        val protectDns: Boolean get() = _protectDns

        private val _jniInitialized = AtomicBoolean(false)
        val jniInitialized: Boolean
            get() = _jniInitialized.get()

        // Track native library loading status
        private val _libraryLoaded = AtomicBoolean(false)
        val isLibraryLoaded: Boolean
            get() = _libraryLoaded.get()

        @JvmStatic
        external fun nativeStartRootTransparentProxy(): Int

        @JvmStatic
        external fun nativeStopRootTransparentProxy(): Boolean

        @JvmStatic external fun nativeStartRootDns(): Int
        @JvmStatic external fun nativeStopRootDns(): Boolean
        @JvmStatic external fun nativeConfigFingerprint(): String?
        @JvmStatic external fun nativeStopProxy()
        @JvmStatic external fun nativeResolveProbeHost(host: String, dns: String): String?

        private var _libraryLoadError: String? = null
        val libraryLoadError: String?
            get() = _libraryLoadError

        @Volatile private var _vpnFd: Int = -1
        val vpnFd: Int
            get() = _vpnFd

        @Volatile private var startLatch: CountDownLatch? = null

        @Volatile private var instance: ArcadiaPlusVpnService? = null

        private val _isStarting = AtomicBoolean(false)

        fun confirmStarted(fd: Int): Boolean = instance?.confirmSession(fd) ?: false
        fun snapshot(includeFingerprint: Boolean): Map<String, Any?> {
            val service = instance
            if (service != null) synchronized(service) {
                if (instance === service && connected && _vpnFd >= 0 && !service.destroyed.get()) {
                    return mapOf(
                        "isRunning" to true,
                        "fd" to _vpnFd,
                        "protectDns" to _protectDns,
                        "fingerprint" to if (includeFingerprint) nativeConfigFingerprint() else null,
                    )
                }
            }
            return mapOf("isRunning" to false, "fd" to -1)
        }

        fun awaitReady(context: Context): Boolean {
            val latch = synchronized(this) {
                if (isRunning && _vpnFd >= 0) return true
                if (!_isStarting.get()) {
                    // Some devices defer sticky-service restarts. An Activity
                    // returning to the foreground can resume the saved session,
                    // but must never undo an explicit stop or take VPN consent.
                    val prefs = context.getSharedPreferences(SESSION_PREFS, MODE_PRIVATE)
                    if (AndroidRuntime.hasOtherVpn(context) || !prefs.getBoolean("requested", false) ||
                        !prefs.contains("protectDns") ||
                        !java.io.File(context.noBackupFilesDir, "vpn-session.json").isFile ||
                        prepare(context) != null) return false

                    _isStarting.set(true)
                    startLatch = CountDownLatch(1)
                    val intent = Intent(context, ArcadiaPlusVpnService::class.java)
                        .setAction(ACTION_RESUME)
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            context.startForegroundService(intent)
                        } else {
                            context.startService(intent)
                        }
                    } catch (error: Exception) {
                        _isStarting.set(false)
                        startLatch?.countDown()
                        Log.e(TAG, "Could not resume saved VPN session", error)
                        return false
                    }
                }
                startLatch
            }
            try {
                if (latch?.await(30, TimeUnit.SECONDS) != true) return false
            } catch (error: InterruptedException) {
                Thread.currentThread().interrupt()
                return false
            }
            return isRunning && _vpnFd >= 0
        }

        init {
            Log.d(TAG, "=== Native library loading started ===")
            Log.d(TAG, "Device ABI: ${Build.SUPPORTED_ABIS.joinToString(", ")}")
            Log.d(TAG, "Primary ABI: ${Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"}")

            try {
                System.loadLibrary("rust_lib_arcadiaplus")
                _libraryLoaded.set(true)
                _libraryLoadError = null
                Log.d(TAG, "=== Native library loaded successfully ===")
            } catch (e: UnsatisfiedLinkError) {
                _libraryLoaded.set(false)
                _libraryLoadError = e.message ?: "Unknown UnsatisfiedLinkError"
                Log.e(TAG, "=== Failed to load native library ===")
                Log.e(TAG, "Error: ${e.message}")
                Log.e(TAG, "Stack trace:", e)
            } catch (e: Exception) {
                _libraryLoaded.set(false)
                _libraryLoadError = e.message ?: "Unknown error"
                Log.e(TAG, "=== Unexpected error loading native library ===")
                Log.e(TAG, "Error: ${e.message}")
                Log.e(TAG, "Stack trace:", e)
            }
        }

        /** Get detailed library loading information for diagnostics */
        fun getLibraryInfo(context: Context): Map<String, Any> {
            val nativeLibDir = context.applicationInfo.nativeLibraryDir
            val libFile = java.io.File(nativeLibDir, "librust_lib_arcadiaplus.so")

            Log.d(TAG, "=== Library Info ===")
            Log.d(TAG, "Native lib dir: $nativeLibDir")
            Log.d(TAG, "Library file exists: ${libFile.exists()}")
            Log.d(TAG, "Library file size: ${if (libFile.exists()) libFile.length() else 0}")
            Log.d(TAG, "Library loaded: ${_libraryLoaded.get()}")
            Log.d(TAG, "Library load error: ${_libraryLoadError ?: "none"}")

            return mapOf(
                    "loaded" to _libraryLoaded.get(),
                    "path" to nativeLibDir,
                    "fileExists" to libFile.exists(),
                    "fileSize" to (if (libFile.exists()) libFile.length() else 0L),
                    "error" to (_libraryLoadError ?: ""),
                    "supportedAbis" to Build.SUPPORTED_ABIS.toList(),
                    "primaryAbi" to (Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"),
                    "jniInitialized" to _jniInitialized.get()
            )
        }

        @Synchronized
        private fun resetAllState() {
            Log.d(TAG, "=== Resetting all VPN static state ===")
            instance?.let { runningService ->
                Log.d(TAG, "Stopping live VPN service before resetting state")
                runningService.stopVpnInternal()
                return
            }

            connected = false
            _isRunning.set(false)
            _jniInitialized.set(false)
            _vpnFd = -1
            _isStarting.set(false)
            startLatch?.countDown()
            startLatch = null
            instance = null
            Log.d(TAG, "All VPN static state reset complete")
        }

        @Synchronized
        fun startVpnAndGetFd(context: Context, mode: String, allowLan: Boolean, protectDns: Boolean, captureDns: Boolean): Int {
            Log.d(TAG, "=== startVpnAndGetFd called with mode=$mode allowLan=$allowLan ===")

            if (_isRunning.get() && _vpnFd >= 0) {
                Log.d(TAG, "VPN already running, returning existing fd=$_vpnFd")
                return if (_protectDns == protectDns && interceptDns == captureDns) _vpnFd else -1
            }

            if (_isStarting.get()) {
                Log.d(TAG, "VPN start already in progress, waiting...")
                try {
                    val latch = startLatch
                    if (latch != null) {
                        val started = latch.await(10, TimeUnit.SECONDS)
                        if (started && _vpnFd >= 0) {
                            return _vpnFd
                        }
                    }
                } catch (e: InterruptedException) {
                    Log.w(TAG, "Interrupted while waiting for VPN start")
                }
                return -1
            }

            _vpnFd = -1
            _isStarting.set(true)
            startLatch = CountDownLatch(1)

            Log.d(TAG, "Starting VPN service via Intent...")

            val intent =
                    Intent(context, ArcadiaPlusVpnService::class.java).apply {
                        action = ACTION_START
                        putExtra("mode", mode)
                        putExtra("allowLan", allowLan)
                        putExtra("protectDns", protectDns)
                        putExtra("interceptDns", captureDns)
                    }

            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                    Log.d(TAG, "startForegroundService called successfully")
                } else {
                    context.startService(intent)
                    Log.d(TAG, "startService called successfully")
                }
            } catch (e: Exception) {
                Log.e(TAG, "Failed to start VPN service: ${e.message}", e)
                _isStarting.set(false)
                startLatch?.countDown()
                return -1
            }

            try {
                Log.d(TAG, "Waiting for VPN to start (max 10 seconds)...")
                val started = startLatch?.await(10, TimeUnit.SECONDS) ?: false
                _isStarting.set(false)

                if (started && _vpnFd >= 0) {
                    Log.d(TAG, "=== VPN started successfully, fd=$_vpnFd ===")
                    return _vpnFd
                } else {
                    Log.e(TAG, "=== VPN start failed ===")
                    return -1
                }
            } catch (e: InterruptedException) {
                Log.e(TAG, "VPN start interrupted: ${e.message}")
                _isStarting.set(false)
                return -1
            }
        }

        fun stopVpnFromOutside(context: Context): Boolean {
            val service = instance
            if (service != null) {
                service.stopVpnInternal()
            } else {
                context.getSharedPreferences(SESSION_PREFS, MODE_PRIVATE).edit()
                    .putBoolean("requested", false).commit()
                resetAllState()
            }
            return !connected && !isRunning && _vpnFd < 0 && !_isStarting.get()
        }

        fun setProxyMode(mode: ProxyMode) {
            _proxyMode = mode
            Log.d(TAG, "Proxy mode set to: $mode")
            instance?.let { service ->
                service.currentMode = mode
                service.getSharedPreferences(SESSION_PREFS, MODE_PRIVATE).edit()
                    .putString("mode", mode.name.lowercase()).apply()
                service.notification.connected()
            }
        }
    }

    enum class ProxyMode {
        RULE,
        GLOBAL,
        DIRECT
    }

    private var vpnInterface: ParcelFileDescriptor? = null
    private val isStarting = AtomicBoolean(false)
    private var currentMode: ProxyMode = ProxyMode.RULE
    private var wakeLock: PowerManager.WakeLock? = null
    private val destroyed = AtomicBoolean(false)
    private var stopped = false
    private val main = Handler(Looper.getMainLooper())
    // A Flutter engine can disappear between establish() and confirmStarted().
    private val confirmationTimeout = Runnable {
        Thread({
            synchronized(this) {
                if (instance === this && !connected && _isRunning.get()) {
                    Log.w(TAG, "VPN packet processing was never confirmed")
                    stopVpnInternal(stopProxy = true)
                }
            }
        }, "arcadiaplus-vpn-timeout").start()
    }
    private lateinit var notification: VpnNotification
    private val sessionFile get() = java.io.File(noBackupFilesDir, "vpn-session.json")

    @Synchronized
    private fun confirmSession(fd: Int): Boolean {
        if (destroyed.get() || instance !== this || !_isRunning.get() || fd < 0 || _vpnFd != fd) return false
        if (!nativeSaveSession(sessionFile.absolutePath)) return false
        val saved = getSharedPreferences(SESSION_PREFS, MODE_PRIVATE).edit()
            .putBoolean("requested", true)
            .putString("mode", currentMode.name.lowercase())
            .putBoolean("allowLan", _captureLan)
            .putBoolean("interceptDns", interceptDns)
            .putBoolean("protectDns", _protectDns).commit()
        if (saved) {
            main.removeCallbacks(confirmationTimeout)
            connected = true
            notification.connected()
            publishTileState()
            AndroidRuntime.publishVpnState()
        }
        return saved
    }

    // The lock belongs to the active tunnel, not to the Activity. It is
    // released on every startup failure, explicit stop and service teardown.
    @android.annotation.SuppressLint("WakelockTimeout")
    private fun acquireWakeLock() {
        if (wakeLock?.isHeld == true) return
        wakeLock = (getSystemService(POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$packageName:VpnRelay")
            .apply { setReferenceCounted(false); acquire() }
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
    }

    override fun onCreate() {
        super.onCreate()
        Log.d(TAG, "=== VPN Service onCreate ===")

        _isRunning.set(false)
        connected = false
        _vpnFd = -1
        _jniInitialized.set(false)
        isStarting.set(false)

        instance = this
        notification = VpnNotification(this, ::nativeTrafficTotals)

        try {
            Log.d(TAG, "Initializing Rust JNI bridge...")
            _jniInitialized.set(nativeInitRustBridge())
            check(_jniInitialized.get()) { "Native socket protection bridge failed to initialize" }
            Log.d(TAG, "Rust JNI bridge initialized successfully")
        } catch (e: Exception) {
            Log.e(TAG, "Failed to initialize Rust JNI bridge: ${e.message}", e)
            _jniInitialized.set(false)
        } catch (e: UnsatisfiedLinkError) {
            Log.e(TAG, "Native library not loaded: ${e.message}", e)
            _jniInitialized.set(false)
        }

        Log.d(TAG, "VPN Service created, JNI initialized: ${_jniInitialized.get()}")
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Log.d(TAG, "onStartCommand: action=${intent?.action}, startId=$startId")

        val prefs = getSharedPreferences(SESSION_PREFS, MODE_PRIVATE)
        val resumeRequested = intent?.action == ACTION_RESUME ||
            intent?.action == SERVICE_INTERFACE || intent == null
        val recovering = resumeRequested && prefs.getBoolean("requested", false) &&
            prefs.contains("protectDns")
        when {
            intent?.action == ACTION_QUICK_START -> {
                if (connected) { quickRequested.set(false); return START_STICKY }
                startForeground(NOTIFICATION_ID, notification.starting())
                publishTileState()
                AndroidRuntime.run(this, "connect") { success ->
                    quickRequested.set(false)
                    if (!success) {
                        Toast.makeText(this, R.string.vpn_start_failed, Toast.LENGTH_SHORT).show()
                        if (!isRunning) stopSelfResult(startId)
                    }
                    publishTileState()
                }
            }
            recovering || intent?.action == ACTION_START -> {
                if (_isRunning.get() && _vpnFd >= 0) return START_STICKY
                if (AndroidRuntime.hasOtherVpn(this)) {
                    _isStarting.set(false)
                    startLatch?.countDown()
                    stopSelfResult(startId)
                    return START_NOT_STICKY
                }
                if (isStarting.getAndSet(true)) {
                    Log.d(TAG, "VPN start already in progress, ignoring duplicate request")
                    return START_STICKY
                }
                if (recovering && startLatch?.count != 1L) startLatch = CountDownLatch(1)
                _isStarting.set(true)

                val mode = if (recovering) prefs.getString("mode", "rule") ?: "rule"
                    else intent?.getStringExtra("mode") ?: "rule"
                _captureLan = if (recovering) prefs.getBoolean("allowLan", true)
                    else intent?.getBooleanExtra("allowLan", true) ?: true
                _protectDns = if (recovering) prefs.getBoolean("protectDns", false)
                    else intent?.getBooleanExtra("protectDns", false) ?: false
                interceptDns = _protectDns || if (recovering) prefs.getBoolean("interceptDns", true)
                    else intent?.getBooleanExtra("interceptDns", true) ?: true
                currentMode =
                        when (mode.lowercase()) {
                            "global" -> ProxyMode.GLOBAL
                            "direct" -> ProxyMode.DIRECT
                            else -> ProxyMode.RULE
                        }
                _proxyMode = currentMode

                startForeground(NOTIFICATION_ID, notification.starting())
                publishTileState()

                Thread(
                                { startVpn(recovering) },
                                "arcadiaplus-vpn-start",
                        )
                        .start()
            }
            intent?.action == ACTION_STOP -> {
                prefs.edit().putBoolean("requested", false).commit()
                Thread({ stopVpnInternal(stopProxy = true) }, "arcadiaplus-vpn-stop").start()
                return START_NOT_STICKY
            }
            else -> {
                if (!_isRunning.get()) {
                    _isStarting.set(false)
                    startLatch?.countDown()
                    Log.d(TAG, "No action and VPN not running, stopping service")
                    stopSelf()
                    return START_NOT_STICKY
                }
            }
        }
        return START_STICKY
    }

    @Synchronized
    private fun startVpn(recovering: Boolean = false) {
        if (stopped || instance !== this) return
        try {
            check(!destroyed.get()) { "VPN service was destroyed during startup" }
            check(RootBackend.session(this).canStartVpn()) {
                "Stop root capture before starting the VPN"
            }
            acquireWakeLock()
            Log.d(TAG, "=== Starting VPN with mode: $currentMode ===")

            if (!_jniInitialized.get()) {
                Log.w(TAG, "JNI bridge not initialized, attempting to initialize...")
                try {
                    _jniInitialized.set(nativeInitRustBridge())
                    Log.d(TAG, "JNI bridge initialized on retry")
                } catch (e: Exception) {
                    Log.e(TAG, "Failed to initialize JNI bridge on retry: ${e.message}", e)
                }
            } else {
                Log.d(TAG, "JNI bridge already initialized")
            }
            check(_jniInitialized.get()) { "Native socket protection bridge is unavailable" }
            if (recovering) {
                check(nativeRestoreSession(sessionFile.absolutePath)) { "Cannot restore VPN engine and DNS" }
            }

            vpnInterface?.let { oldInterface ->
                try {
                    Log.d(TAG, "Closing old VPN interface...")
                    oldInterface.close()
                    Log.d(TAG, "Closed old VPN interface")
                } catch (e: Exception) {
                    Log.w(TAG, "Error closing old VPN interface: ${e.message}")
                }
            }
            vpnInterface = null
            _vpnFd = -1

            Thread.sleep(200)

            Log.d(TAG, "Building VPN interface...")
            val builder =
                    Builder()
                            .setSession("ArcadiaPlus")
                            .setMtu(1500)
                            .addAddress("198.18.0.1", 16)
                            .addAddress("fd7a:115c:a1e0::1", 126)
                            .setBlocking(false)

            if (interceptDns) builder.addDnsServer("198.18.0.2")
            if (_protectDns) {
                builder.addDnsServer("fd7a:115c:a1e0::2")
                builder.addRoute("0.0.0.0", 0)
                builder.addRoute("::", 0)
            } else if (_captureLan || Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                builder.addRoute("0.0.0.0", 0)
                builder.addRoute("::", 0)
                if (!_captureLan && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    for ((address, prefixLength) in VpnRoutes.lanPrefixes) {
                        builder.excludeRoute(IpPrefix(address, prefixLength))
                    }
                }
            } else {
                for ((address, prefixLength) in VpnRoutes.withoutLan()) {
                    builder.addRoute(address, prefixLength)
                }
            }

            if (!_protectDns) builder.addDisallowedApplication(packageName)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                builder.setMetered(false)
            }

            var retryCount = 0
            val maxRetries = 5
            var lastError: Exception? = null

            while (retryCount < maxRetries && vpnInterface == null) {
                try {
                    Log.d(
                            TAG,
                            "Calling builder.establish() (attempt ${retryCount + 1}/$maxRetries)..."
                    )
                    vpnInterface = builder.establish()

                    if (vpnInterface == null && retryCount < maxRetries - 1) {
                        if (prepare(this) != null) throw SecurityException("VPN consent revoked")
                        Log.w(TAG, "establish() returned null, waiting before retry...")
                        val waitTime = 500L + (retryCount * 500L)
                        Thread.sleep(waitTime)
                        retryCount++
                    } else {
                        break
                    }
                } catch (e: SecurityException) {
                    throw e
                } catch (e: Exception) {
                    lastError = e
                    Log.w(TAG, "establish() failed (attempt ${retryCount + 1}): ${e.message}")
                    if (retryCount < maxRetries - 1) {
                        val waitTime = 500L + (retryCount * 500L)
                        Thread.sleep(waitTime)
                    }
                    retryCount++
                }
            }

            if (vpnInterface != null) {
                val fd = vpnInterface!!.fd
                check(!destroyed.get()) { "VPN service was destroyed during startup" }
                if (recovering) {
                    check(nativeResumePackets(fd)) { "Cannot restart VPN packet processing" }
                }
                _vpnFd = fd
                _isRunning.set(true)
                if (recovering) {
                    check(confirmSession(fd)) { "Cannot save restored VPN session" }
                } else {
                    main.postDelayed(confirmationTimeout, 15_000L)
                }

                Log.d(TAG, "=== VPN STARTED SUCCESSFULLY ===")
                Log.d(TAG, "  fd=$fd")
                Log.d(TAG, "  JNI initialized=${_jniInitialized.get()}")
                Log.d(TAG, "  mode=$currentMode")
                Log.d(TAG, "  retries=$retryCount")

                startLatch?.countDown()
            } else {
                Log.e(TAG, "=== VPN FAILED TO START ===")
                Log.e(TAG, "builder.establish() returned null after $maxRetries attempts")
                if (lastError != null) {
                    Log.e(TAG, "Last error: ${lastError.message}")
                }
                stopVpnInternal(stopProxy = recovering)
            }
        } catch (e: Exception) {
            Log.e(TAG, "=== VPN START EXCEPTION ===", e)
            Log.e(TAG, "Error: ${e.message}")
            stopVpnInternal(stopProxy = recovering)
        } finally {
            isStarting.set(false)
            _isStarting.set(false)
            publishTileState()
        }
    }

    @Synchronized
    private fun stopVpnInternal(stopProxy: Boolean = false) {
        if (stopped || instance !== this) return
        stopped = true
        main.removeCallbacks(confirmationTimeout)
        stopRequested.set(true)
        Log.d(TAG, "=== stopVpnInternal called ===")
        getSharedPreferences(SESSION_PREFS, MODE_PRIVATE).edit().putBoolean("requested", false).commit()
        connected = false
        if (isLibraryLoaded) nativeForgetSession()
        releaseWakeLock()

        _isRunning.set(false)
        _vpnFd = -1
        _isStarting.set(false)
        startLatch?.countDown()
        startLatch = null
        isStarting.set(false)

        try {
            if (isLibraryLoaded) nativeClearRustBridge()
            _jniInitialized.set(false)
        } catch (e: Exception) {
            Log.w(TAG, "Native teardown failed: ${e.message}")
        }

        // Close VPN interface
        vpnInterface?.let { pfd ->
            try {
                Log.d(TAG, "Closing VPN interface fd=${pfd.fd}...")
                pfd.close()
                Log.d(TAG, "VPN interface closed successfully")
            } catch (e: Exception) {
                Log.w(TAG, "Error closing VPN interface: ${e.message}")
            }
        }
        vpnInterface = null

        if (stopProxy && isLibraryLoaded) {
            RootBackend.session(this).stopProxyIfIdle(::nativeStopProxy)
        }
        stopRequested.set(false)
        AndroidRuntime.publishVpnState()
        publishTileState()

        // Stop foreground service
        stopForegroundCompat()

        // Stop the service
        stopSelf()

        // Clear instance reference
        instance = null

        Log.d(TAG, "=== VPN service stopped completely ===")
    }

    private fun publishTileState() {
        sendBroadcast(Intent(ArcadiaPlusTileService.ACTION_STATE_CHANGED).setPackage(packageName))
        android.service.quicksettings.TileService.requestListeningState(
            this, android.content.ComponentName(this, ArcadiaPlusTileService::class.java))
    }

    private fun stopForegroundCompat() {
        stopForeground(STOP_FOREGROUND_REMOVE)
    }

    override fun onDestroy() {
        destroyed.set(true)
        notification.close()
        // Native joins and a racing establish() can take seconds. Never wait
        // for the startup monitor on Android's main thread.
        Thread({ destroyResources() }, "arcadiaplus-vpn-destroy").start()
        super.onDestroy()
    }

    @Synchronized
    private fun destroyResources() {
        main.removeCallbacks(confirmationTimeout)
        releaseWakeLock()
        Log.d(TAG, "onDestroy called")
        val ownsState = instance === this
        if (ownsState) {
            stopRequested.set(false)
            connected = false
            _isRunning.set(false)
            _vpnFd = -1
            isStarting.set(false)
            instance = null
            startLatch?.countDown()
            startLatch = null
            publishTileState()
        }

        try {
            if (ownsState && _jniInitialized.getAndSet(false)) nativeClearRustBridge()
        } catch (e: Exception) {
            Log.w(TAG, "Failed to clear Rust JNI bridge: ${e.message}")
        }

        try { vpnInterface?.close() }
        catch (error: Exception) { Log.w(TAG, "Cannot close destroyed VPN interface", error) }
        vpnInterface = null
    }

    override fun onRevoke() {
        Log.d(TAG, "VPN permission revoked")
        getSharedPreferences(SESSION_PREFS, MODE_PRIVATE).edit().putBoolean("requested", false).commit()
        // stopVpnInternal calls stopSelf after JNI teardown. The default
        // onRevoke would race it by asking Android to destroy the service now.
        Thread({ stopVpnInternal(stopProxy = true) }, "arcadiaplus-vpn-revoke").start()
    }
}
