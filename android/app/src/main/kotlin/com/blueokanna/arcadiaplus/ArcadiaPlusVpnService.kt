package com.blueokanna.arcadiaplus

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.IpPrefix
import android.net.NetworkCapabilities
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
    private external fun nativeClearRustBridge(): Boolean
    private external fun nativeSaveSession(path: String): Boolean
    private external fun nativeRestoreSession(path: String): Boolean
    private external fun nativeStartPackets(fd: Int, mode: Int): Boolean
    private external fun nativeForgetSession()
    private external fun nativeTrafficTotals(): LongArray?

    companion object {
        private const val TAG = "ArcadiaPlusVpnService"
        private const val SESSION_PREFS = "vpn_session"
        const val ACTION_START = "com.blueokanna.arcadiaplus.START_VPN"
        private const val ACTION_QUICK_START = "com.blueokanna.arcadiaplus.QUICK_START"
        private const val ACTION_RESUME = "com.blueokanna.arcadiaplus.RESUME_VPN"
        const val NOTIFICATION_CHANNEL_ID = "arcadiaplus_vpn"
        const val NOTIFICATION_ID = 1

        private val _isRunning = AtomicBoolean(false)
        @Volatile var connected = false
            private set
        private val quickRequested = AtomicBoolean(false)
        private val stopRequested = AtomicBoolean(false)
        val transitioning: Boolean get() = quickRequested.get() || stopRequested.get() || _isStarting.get() || (isRunning && !connected) || bridge.cleanupPending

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

        fun quickStop() {
            instance?.requestDisconnect()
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

        private val bridge = VpnBridge()
        private val serviceState = Any()
        // A stopped snapshot retires only sessions that were actually confirmed.
        // A pending establish() may still be confirmed after a passive status read.
        private var lastConfirmed = 0L
        val jniInitialized: Boolean
            get() = bridge.ready(instance?.networkToken)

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
        @JvmStatic external fun nativeStopProxy(): Boolean
        @JvmStatic external fun nativeResolveProbeHost(host: String, dns: String): String?
        @JvmStatic private external fun nativeNetworkChanged(addresses: String): Boolean

        private var _libraryLoadError: String? = null
        val libraryLoadError: String?
            get() = _libraryLoadError

        @Volatile private var _vpnFd: Int = -1
        val vpnFd: Int
            get() = _vpnFd

        @Volatile private var startLatch: CountDownLatch? = null

        @Volatile private var instance: ArcadiaPlusVpnService? = null
        // A previous service can still be shutting down on a worker thread.
        private val routes = PhysicalRoutePublisher()

        internal fun updateUncapturedNetwork(context: Context) {
            if (!isLibraryLoaded || transitioning || isRunning) return
            val manager = context.getSystemService(ConnectivityManager::class.java) ?: return
            routes.updateWhileIdle({
                val network = manager.activeNetwork
                val capabilities = network?.let { manager.getNetworkCapabilities(it) }
                val addresses = if (network != null &&
                    capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) == true
                ) {
                    manager.getLinkProperties(network)?.dnsServers.orEmpty()
                        .mapNotNull { it.hostAddress }.take(16)
                } else emptyList()
                if (network == manager.activeNetwork) {
                    network?.networkHandle to addresses.joinToString(",")
                } else null to ""
            }, ::nativeNetworkChanged)
        }

        private val _isStarting = AtomicBoolean(false)

        fun confirmStarted(fd: Int, session: Long): Boolean =
            instance?.confirmStart(fd, session) ?: false
        fun snapshot(includeFingerprint: Boolean): Map<String, Any?> {
            val session = synchronized(serviceState) { lastConfirmed.takeIf { connected } }
            val fingerprint = if (includeFingerprint && session != null) nativeConfigFingerprint() else null
            return synchronized(serviceState) {
                if (!connected || _vpnFd < 0 || instance?.destroyed?.get() != false) {
                    mapOf("isRunning" to false, "fd" to -1, "session" to lastConfirmed)
                } else {
                    mapOf("isRunning" to true, "fd" to _vpnFd, "session" to lastConfirmed,
                        "protectDns" to _protectDns, "fingerprint" to fingerprint?.takeIf { session == lastConfirmed })
                }
            }
        }

        fun awaitReady(context: Context): Boolean {
            val latch = synchronized(this) {
                if (isRunning && _vpnFd >= 0) return true
                if (!_isStarting.get()) {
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
                    "jniInitialized" to jniInitialized
            )
        }

        @Synchronized
        internal fun startVpnAndGetFd(context: Context, mode: String, allowLan: Boolean, protectDns: Boolean, captureDns: Boolean): VpnStart? {
            Log.d(TAG, "=== startVpnAndGetFd called with mode=$mode allowLan=$allowLan ===")

            fun result(latch: CountDownLatch?): VpnStart? = synchronized(serviceState) {
                val service = instance ?: return@synchronized null
                if (service.destroyed.get() || service.stopped || latch !== startLatch || !isRunning ||
                    _protectDns != protectDns || interceptDns != captureDns || _captureLan != allowLan ||
                    !service.currentMode.name.equals(mode, ignoreCase = true)) return@synchronized null
                service.start?.takeIf { it.fd == _vpnFd }
            }

            if (isRunning) return result(startLatch)
            if (_isStarting.get()) {
                val pending = startLatch ?: return null
                return try {
                    if (pending.await(10, TimeUnit.SECONDS)) result(pending) else null
                } catch (e: InterruptedException) {
                    Thread.currentThread().interrupt()
                    null
                }
            }

            val latch = CountDownLatch(1)
            synchronized(serviceState) {
                if (isRunning || stopRequested.get()) return null
                _isStarting.set(true)
                startLatch = latch
            }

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
                synchronized(serviceState) { if (startLatch === latch) _isStarting.set(false) }
                latch.countDown()
                return null
            }

            return try {
                if (latch.await(10, TimeUnit.SECONDS)) result(latch) else null
            } catch (e: InterruptedException) {
                Thread.currentThread().interrupt()
                null
            } finally {
                synchronized(serviceState) { if (startLatch === latch) _isStarting.set(false) }
            }
        }

        fun stopVpnFromOutside(context: Context, session: Long, stopProxy: Boolean): Boolean {
            val service = synchronized(serviceState) {
                if (session != lastConfirmed || _isStarting.get() && !connected) return false
                instance
            }
            if (service != null) synchronized(service) {
                if (instance !== service || service.start?.session != session) return false
                service.stopVpnInternal(stopProxy)
            } else {
                fun idle() = synchronized(serviceState) {
                    instance == null && session == lastConfirmed && !_isStarting.get()
                }
                val finish: (() -> Unit)? = if (!stopProxy) null else ({
                    RootBackend.session(context).stopProxyIfIdle {
                        if (idle()) check(nativeStopProxy()) { "Proxy shutdown failed" }
                    }
                })
                if (!bridge.retryCleanup(::idle, finish)) return false
                synchronized(serviceState) {
                    if (!idle() || stopProxy && RootBackend.hasResources() == true) return false
                    context.getSharedPreferences(SESSION_PREFS, MODE_PRIVATE).edit()
                        .putBoolean("requested", false).apply()
                }
            }
            return synchronized(serviceState) {
                session == lastConfirmed && instance == null && !connected && !isRunning &&
                    _vpnFd < 0 && !_isStarting.get() && !bridge.cleanupPending
            }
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

    enum class ProxyMode(val code: Int) {
        RULE(3),
        GLOBAL(1),
        DIRECT(2)
    }

    private var vpnInterface: ParcelFileDescriptor? = null
    private var start: VpnStart? = null
    private val isStarting = AtomicBoolean(false)
    @Volatile private var currentMode: ProxyMode = ProxyMode.RULE
    private var wakeLock: PowerManager.WakeLock? = null
    private val destroyed = AtomicBoolean(false)
    @Volatile private var stopped = false
    private val networkToken = Any()
    private val main = Handler(Looper.getMainLooper())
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
    private var physicalNetworks: PhysicalNetworks? = null
    private val sessionFile get() = java.io.File(noBackupFilesDir, "vpn-session.json")

    @Synchronized
    private fun confirmStart(fd: Int, session: Long): Boolean {
        if (instance !== this || stopped || destroyed.get() || !isRunning ||
            start?.matches(fd, session) != true) return false
        if (connected) return true
        var success = false
        try {
            success = confirmSession(fd, currentMode.code)
            return success
        } finally {
            if (!success) stopVpnInternal()
        }
    }

    private fun confirmSession(fd: Int, mode: Int): Boolean {
        if (destroyed.get() || instance !== this || !_isRunning.get() || fd < 0 || _vpnFd != fd) return false
        val saved = bridge.runIfOwner(networkToken) {
            if (!nativeStartPackets(fd, mode) || destroyed.get() || instance !== this) {
                return@runIfOwner false
            }
            if (!nativeSaveSession(sessionFile.absolutePath) || destroyed.get() || instance !== this) {
                return@runIfOwner false
            }
            getSharedPreferences(SESSION_PREFS, MODE_PRIVATE).edit()
                .putBoolean("requested", true)
                .putString("mode", currentMode.name.lowercase())
                .putBoolean("allowLan", _captureLan)
                .putBoolean("interceptDns", interceptDns)
                .putBoolean("protectDns", _protectDns).commit()
        }
        synchronized(serviceState) {
            if (!saved || instance !== this || destroyed.get()) return false
            lastConfirmed = checkNotNull(start).session
            connected = true
        }
        main.removeCallbacks(confirmationTimeout)
        notification.connected()
        publishTileState()
        AndroidRuntime.publishVpnState()
        return true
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

        synchronized(serviceState) {
            _isRunning.set(false)
            stopRequested.set(false)
            connected = false
            _vpnFd = -1
            instance = this
        }
        routes.attach(networkToken)
        notification = VpnNotification(this, ::nativeTrafficTotals, ::requestDisconnect)
        physicalNetworks = PhysicalNetworks.watch(this) { publishNetwork(it) }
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

    private fun publishNetwork(route: PhysicalRoute?, initial: Boolean = false): Boolean {
        if (instance !== this || stopped || destroyed.get() || !isLibraryLoaded) return true
        return routes.update(networkToken, route, initial, ::nativeNetworkChanged)
    }

    private fun clearNetwork() {
        routes.detach(networkToken) {
            if (isLibraryLoaded) nativeNetworkChanged(it)
        }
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

            fun openBridge(): Boolean = bridge.open(
                networkToken, { instance === this && !destroyed.get() && !stopped },
                ::nativeInitRustBridge,
                {
                    check(nativeClearRustBridge()) { "VPN packet worker or socket protection still active" }
                    // A failed join must retain the descriptor until cleanup succeeds.
                    closeInterface()
                },
            )
            try {
                check(isLibraryLoaded) { "VPN library is unavailable" }
                if (!openBridge()) {
                    check(openBridge()) { "Native socket protection bridge is unavailable" }
                }
            } catch (error: UnsatisfiedLinkError) {
                throw IllegalStateException("Missing VPN native bridge", error)
            }
            // Recovery can need DNS before the first debounced link callback.
            publishNetwork(physicalNetworks?.initialRoute(), initial = true)
            if (recovering) {
                check(bridge.runIfOwner(networkToken) { nativeRestoreSession(sessionFile.absolutePath) }) {
                    "Cannot restore VPN engine and DNS"
                }
            }

            check(vpnInterface == null) { "Previous VPN interface is still active" }
            Log.d(TAG, "Building VPN interface...")
            val builder =
                    Builder()
                            .setSession("ArcadiaPlus")
                            .setMtu(1500)
                            .addAddress("198.18.0.1", 16)
                            .addAddress("fd7a:115c:a1e0::1", 126)
                            .setBlocking(false)

            if (interceptDns) builder.addDnsServer("198.18.0.2")
            if (_protectDns) builder.addDnsServer("fd7a:115c:a1e0::2")
            val exclusions = VpnRoutes.exclusions(_captureLan, _protectDns)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                builder.addRoute("0.0.0.0", 0)
                builder.addRoute("::", 0)
                for ((address, prefixLength) in exclusions) {
                    builder.excludeRoute(IpPrefix(address, prefixLength))
                }
            } else {
                for ((address, prefixLength) in VpnRoutes.withoutLan(exclusions)) {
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
                check(instance === this && !destroyed.get()) { "VPN service replaced during startup" }
                try {
                    Log.d(
                            TAG,
                            "Calling builder.establish() (attempt ${retryCount + 1}/$maxRetries)..."
                    )
                    // An old establish() completing last would replace the new
                    // system tunnel even if we discarded its fd afterwards.
                    if (!bridge.runIfOwner(networkToken) {
                            if (instance !== this || destroyed.get()) return@runIfOwner false
                            vpnInterface = builder.establish()
                            true
                        }) break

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
                check(instance === this && !destroyed.get()) { "VPN service was destroyed during startup" }
                synchronized(serviceState) {
                    check(instance === this && !destroyed.get()) { "VPN service replaced during startup" }
                    start = VpnStart(fd)
                    _vpnFd = fd
                    _isRunning.set(true)
                }
                if (recovering) {
                    check(confirmSession(fd, 0)) { "Cannot restart VPN packet processing and save the session" }
                } else {
                    main.postDelayed(confirmationTimeout, 15_000L)
                }

                Log.d(TAG, "=== VPN STARTED SUCCESSFULLY ===")
                Log.d(TAG, "  fd=$fd")
                Log.d(TAG, "  JNI initialized=$jniInitialized")
                Log.d(TAG, "  mode=$currentMode")
                Log.d(TAG, "  retries=$retryCount")

                synchronized(serviceState) { if (instance === this) startLatch?.countDown() }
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
            synchronized(serviceState) { if (instance === this) _isStarting.set(false) }
            publishTileState()
        }
    }

    private fun requestDisconnect() {
        val session = synchronized(serviceState) {
            if (instance !== this || destroyed.get() || stopped || !connected ||
                !stopRequested.compareAndSet(false, true)) return
            lastConfirmed
        }
        Thread({
            synchronized(this) {
                if (instance === this && start?.session == session) stopVpnInternal(stopProxy = true)
            }
        }, "arcadiaplus-vpn-stop").start()
    }

    @Synchronized
    private fun stopVpnInternal(stopProxy: Boolean = false) {
        if (stopped || instance !== this) return
        stopped = true
        clearNetwork()
        main.removeCallbacks(confirmationTimeout)
        synchronized(serviceState) {
            if (instance !== this) return
            stopRequested.set(true)
            connected = false
            _isRunning.set(false)
            _vpnFd = -1
            _isStarting.set(false)
            startLatch?.countDown()
            startLatch = null
            isStarting.set(false)
        }
        Log.d(TAG, "=== stopVpnInternal called ===")
        releaseWakeLock()

        try {
            bridge.runIfOwner(networkToken) {
                getSharedPreferences(SESSION_PREFS, MODE_PRIVATE).edit().putBoolean("requested", false).commit()
                nativeForgetSession()
                true
            }
        } catch (error: RuntimeException) {
            Log.w(TAG, "Could not remove saved VPN session", error)
        } finally {
            clearBridge(stopProxy)
        }
        synchronized(serviceState) {
            if (instance !== this) return
            stopRequested.set(false)
            instance = null
        }
        AndroidRuntime.publishVpnState()
        publishTileState()
        stopForegroundCompat()
        stopSelf()
        Log.d(TAG, "=== VPN service stopped completely ===")
    }

    private fun clearBridge(stopProxy: Boolean = false) {
        val session = synchronized(serviceState) { lastConfirmed }
        fun current() = synchronized(serviceState) {
            instance === this || instance == null && session == lastConfirmed && !_isStarting.get()
        }
        val finish: (() -> Unit)? = if (!stopProxy) null else ({
            RootBackend.session(this).stopProxyIfIdle {
                if (current()) check(nativeStopProxy()) { "Proxy shutdown failed" }
            }
        })
        try {
            bridge.close(networkToken, finish)
        } catch (e: Exception) {
            Log.w(TAG, "Native teardown failed: ${e.message}")
            // A notification or revocation may have no Flutter isolate left
            // to request cleanup. Never block the main thread on a retry.
            try {
                bridge.retryCleanup(::current)
            } catch (retry: Exception) {
                Log.w(TAG, "Native teardown still pending: ${retry.message}")
            }
        }
    }

    private fun closeInterface() {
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
        physicalNetworks?.close()
        physicalNetworks = null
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
        clearNetwork()
        val ownsState = synchronized(serviceState) {
            if (instance !== this) false else {
                stopRequested.set(false)
                connected = false
                _isRunning.set(false)
                _vpnFd = -1
                isStarting.set(false)
                _isStarting.set(false)
                instance = null
                startLatch?.countDown()
                startLatch = null
                true
            }
        }
        if (ownsState) publishTileState()

        clearBridge()
    }

    override fun onRevoke() {
        Log.d(TAG, "VPN permission revoked")
        synchronized(serviceState) {
            if (instance !== this) return
            stopRequested.set(true)
            getSharedPreferences(SESSION_PREFS, MODE_PRIVATE).edit().putBoolean("requested", false).apply()
        }
        // stopVpnInternal calls stopSelf after JNI teardown. The default
        // onRevoke would race it by asking Android to destroy the service now.
        Thread({ stopVpnInternal(stopProxy = true) }, "arcadiaplus-vpn-revoke").start()
    }
}
