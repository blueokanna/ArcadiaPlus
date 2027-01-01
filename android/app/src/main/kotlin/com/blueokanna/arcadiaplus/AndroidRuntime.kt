package com.blueokanna.arcadiaplus

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.NetworkCapabilities
import android.net.Network
import android.net.VpnService
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** One Dart isolate owns profile files, rule updates and engine transitions. A job or tile
 * can borrow it without creating a window. The tunnel itself lives in VpnService and Rust. */
internal object AndroidRuntime {
    private val main = Handler(Looper.getMainLooper())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var engine: FlutterEngine? = null
    private var commands: MethodChannel? = null
    private var platform: MethodChannel? = null
    @Volatile private var activity: MainActivity? = null
    private var rootClose: Job? = null
    private var ready = false
    private var jobs = 0
    private val queued = mutableListOf<() -> Unit>()
    private val startupTimeout = Runnable {
        if (!ready && queued.isNotEmpty()) {
            Log.w("ArcadiaRuntime", "Dart did not acknowledge startup")
            drainQueue()
        }
    }
    private var connectivity: ConnectivityManager? = null
    private val routes = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = changed()
        override fun onLost(network: Network) = changed()
        override fun onLinkPropertiesChanged(network: Network, props: LinkProperties) = changed()
        private fun changed() {
            val context = activity?.applicationContext ?: return
            scope.launch {
                try {
                    withContext(Dispatchers.IO) { ArcadiaPlusVpnService.updateUncapturedNetwork(context) }
                } catch (error: RuntimeException) {
                    Log.w("ArcadiaRuntime", "Physical DNS refresh deferred", error)
                }
                if (ready) platform?.invokeMethod("networkChanged", null)
            }
        }
    }

    // The tile and scheduled job can start before there is a Flutter engine.
    // SharedPreferences.getInstance() uses the flutter. prefix on Android.
    fun usageAcknowledged(context: Context): Boolean =
        try {
            context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .getBoolean("flutter.usageNoticeAcknowledged", false)
        } catch (_: ClassCastException) {
            false
        }

    fun attach(host: MainActivity): FlutterEngine {
        val result = obtain(host, background = false)
        activity = host
        if (connectivity == null) {
            try {
                val service = host.applicationContext.getSystemService(ConnectivityManager::class.java)
                service.registerDefaultNetworkCallback(routes)
                connectivity = service
            } catch (error: RuntimeException) {
                Log.w("ArcadiaRuntime", "Default network events unavailable", error)
            }
        }
        if (ready) {
            val current = commands
            val owner = java.lang.ref.WeakReference(host)
            scope.launch {
                rootClose?.join()
                if (activity != null && activity === owner.get() && commands === current) {
                    current?.invokeMethod("showUi", null)
                }
            }
        }
        return result
    }

    fun detach(host: MainActivity) {
        if (activity !== host) return
        activity = null
        if (!host.isChangingConfigurations) {
            val context = host.applicationContext
            val previous = rootClose
            rootClose = scope.launch {
                previous?.join()
                withContext(Dispatchers.IO) {
                    val session = RootBackend.session(context)
                    synchronized(session) {
                        if (session.hasResources()) {
                            session.stop()
                            if (session.hasResources()) session.stop()
                            if (!session.hasResources() && ArcadiaPlusVpnService.isLibraryLoaded) {
                                if (!ArcadiaPlusVpnService.nativeStopProxy()) {
                                    Log.w("ArcadiaRuntime", "Root proxy shutdown failed")
                                }
                            }
                            publishRootChange(context)
                        }
                    }
                }
            }
        }
        releaseIfIdle()
    }

    private fun drainQueue() {
        main.removeCallbacks(startupTimeout)
        val pending = queued.toList()
        queued.clear()
        pending.forEach { it() }
    }

    fun run(context: Context, command: String, finished: (Boolean) -> Unit) {
        jobs++
        var done = false
        fun complete(ok: Boolean) {
            if (done) return
            done = true
            jobs--
            try { finished(ok) } finally { releaseIfIdle() }
        }
        try {
            obtain(context, background = true)
            fun dispatch() {
                val channel = commands
                if (!ready || channel == null) return complete(false)
                try {
                    channel.invokeMethod(command, null, object : MethodChannel.Result {
                        override fun success(result: Any?) = complete(result == true)
                        override fun error(code: String, message: String?, details: Any?) = complete(false)
                        override fun notImplemented() = complete(false)
                    })
                } catch (error: RuntimeException) {
                    Log.e("ArcadiaRuntime", "Cannot dispatch $command", error)
                    complete(false)
                }
            }
            if (ready) {
                dispatch()
            } else {
                if (queued.isEmpty()) main.postDelayed(startupTimeout, 30_000L)
                queued.add(::dispatch)
            }
        } catch (error: RuntimeException) {
            Log.e("ArcadiaRuntime", "Cannot start $command", error)
            complete(false)
        }
    }

    private fun obtain(context: Context, background: Boolean): FlutterEngine {
        engine?.let { return it }
        val app = context.applicationContext
        val next = FlutterEngine(app)
        engine = next
        val messenger = next.dartExecutor.binaryMessenger
        platform = MethodChannel(messenger, "com.arcadiaplus/proxy").also { channel ->
            channel.setMethodCallHandler { call, result -> handle(app, call, result) }
        }
        MethodChannel(messenger, "com.arcadiaplus/appearance").setMethodCallHandler { call, result ->
            when (call.method) {
                "wallpaperColor" -> scope.launch {
                    result.success(withContext(Dispatchers.IO) { DeviceAppearance.wallpaperColor(app) })
                }
                "pickWallpaper", "pickProfileQr" -> activity?.pickImage(
                    result, scanQr = call.method == "pickProfileQr",
                ) ?: result.success(null)
                "feedback" -> {
                    when (val kind = call.arguments as? String) {
                        "selection", "action", "scroll" -> {
                            try {
                                activity?.let { DeviceAppearance.feedback(it, kind) }
                            } catch (_: RuntimeException) {
                            }
                        }
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        commands = MethodChannel(messenger, "com.arcadiaplus/runtime").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "ready" -> {
                        ready = true
                        result.success(activity != null)
                        drainQueue()
                    }
                    "acknowledgeUsage" -> {
                        if (usageAcknowledged(app)) {
                            activity?.onUsageAcknowledged(requestNotifications = call.arguments == true)
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        val entry = if (background) DartEntrypoint(
            FlutterInjector.instance().flutterLoader().findAppBundlePath(), "androidServiceMain"
        ) else DartEntrypoint.createDefault()
        try {
            next.dartExecutor.executeDartEntrypoint(entry)
        } catch (error: RuntimeException) {
            destroyEngine()
            throw error
        }
        return next
    }

    fun readImage(context: Context, uri: android.net.Uri, scanQr: Boolean, result: MethodChannel.Result) {
        scope.launch {
            try {
                val value = withContext(Dispatchers.IO) {
                    val file = PickedImage.copy(context, uri)
                    if (scanQr) {
                        try { ProfileQrPhoto.scan(file) } finally { file.delete() }
                    } else file.absolutePath
                }
                result.success(value)
            } catch (_: PickedImage.TooLarge) {
                result.error("limit", "Image exceeds the size limit", null)
            } catch (_: Exception) {
                result.error("read", "Cannot read the selected image", null)
            } catch (_: OutOfMemoryError) {
                result.error("read", "Insufficient memory for this image", null)
            }
        }
    }

    private fun releaseIfIdle() {
        // FlutterActivity must detach its view and plugins before engine destruction.
        main.post {
            if (activity == null && jobs == 0) {
                try {
                    connectivity?.unregisterNetworkCallback(routes)
                } catch (error: RuntimeException) {
                    Log.w("ArcadiaRuntime", "Default network callback already unavailable", error)
                }
                connectivity = null
                destroyEngine()
            }
        }
    }

    private fun destroyEngine() {
        main.removeCallbacks(startupTimeout)
        platform?.setMethodCallHandler(null)
        commands?.setMethodCallHandler(null)
        platform = null
        commands = null
        ready = false
        val previous = engine
        engine = null
        previous?.destroy()
    }

    fun publishVpnState() {
        main.post {
            if (ready) platform?.invokeMethod("vpnStatusChanged", ArcadiaPlusVpnService.snapshot(false))
        }
    }

    fun hasOtherVpn(context: Context): Boolean {
        val connectivity = context.getSystemService(ConnectivityManager::class.java)
        if (ArcadiaPlusVpnService.isRunning) return false
        @Suppress("DEPRECATION")
        return connectivity.allNetworks.any { network ->
            connectivity.getNetworkCapabilities(network)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
        }
    }

    private fun rootCapture(
        context: Context, owner: MainActivity?, activate: Boolean, protectDns: Boolean = false,
    ): Map<String, Any> {
        val session = RootBackend.session(context)
        return synchronized(session) {
            val blocked = when {
                owner == null || activity !== owner -> "Root permission requires the app to be open"
                activate && (ArcadiaPlusVpnService.isRunning || ArcadiaPlusVpnService.transitioning) ->
                    "Android VPN has not stopped"
                else -> null
            }
            if (blocked == null) {
                if (activate) session.start(protectDns) else session.probe()
            } else {
                session.status() + mapOf(
                    "ready" to false, "active" to false, "tcpRedirect" to false,
                    "cleanupPending" to session.hasResources(), "reason" to blocked,
                )
            }
        }
    }

    private fun publishRootChange(context: Context) {
        context.sendBroadcast(Intent(ArcadiaPlusTileService.ACTION_STATE_CHANGED).setPackage(context.packageName))
    }

    private fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        val owner = activity
        fun worker(waitForRootClose: Boolean = false, block: () -> Any?) {
            scope.launch {
                if (waitForRootClose) rootClose?.join()
                try { result.success(withContext(Dispatchers.IO) { block() }) }
                catch (error: Exception) { result.error("VPN_SERVICE", error.message, null) }
            }
        }
        fun rootWorker(block: () -> Any?) = worker(waitForRootClose = true) {
            val busy = RootBackend.hasResources()
            val status = block()
            if (busy != RootBackend.hasResources()) publishRootChange(context)
            status
        }
        when (call.method) {
            "stageRuleFile" -> worker {
                RuleFileIO.stage(
                    context.filesDir, context.cacheDir,
                    java.io.File(call.argument<String>("source") ?: return@worker null),
                    java.io.File(call.argument<String>("staging") ?: return@worker null),
                )
            }
            "ruleFileDigest" -> worker {
                RuleFileIO.digest(
                    context.filesDir, context.cacheDir,
                    java.io.File(call.argument<String>("path") ?: return@worker null),
                )
            }
            "prepareDomainRules" -> worker {
                DomainRuleFile.prepare(
                    context.filesDir, context.cacheDir,
                    java.io.File(call.argument<String>("staging") ?: return@worker null),
                )
            }
            "readProfilePreview" -> worker {
                ProfilePreview.read(
                    context.filesDir, call.argument<String>("name") ?: "",
                    call.argument<Int>("head") ?: -1, call.argument<Int>("tail") ?: -1,
                    call.argument<String>("digest") ?: "",
                )
            }
            "startVpn" -> {
                if (hasOtherVpn(context)) {
                    result.error("VPN_BUSY", "Another VPN is active. Use Root capture or disconnect it first.", null)
                    return
                }
                val mode = call.argument<String>("mode") ?: "rule"
                val lan = call.argument<Boolean>("allowLan") ?: true
                val protectDns = call.argument<Boolean>("protectDns") == true
                val interceptDns = protectDns || call.argument<Boolean>("interceptDns") != false
                fun establish() = worker {
                    val start = ArcadiaPlusVpnService.startVpnAndGetFd(context, mode, lan, protectDns, interceptDns)
                    mapOf("success" to (start != null), "fd" to (start?.fd ?: -1),
                        "session" to start?.session, "mode" to mode)
                }
                if (RootBackend.hasResources() == true) {
                    result.error("ROOT_BUSY", "Stop root capture before starting the VPN", null)
                    return
                }
                try {
                    val consent = VpnService.prepare(context)
                    if (consent == null) {
                        establish()
                    } else {
                        activity?.requestVpnConsent(consent) { granted ->
                            if (granted) establish()
                            else result.success(mapOf("success" to false, "cancelled" to true))
                        } ?: result.error("VPN_CONSENT", "VPN authorization required", null)
                    }
                } catch (error: RuntimeException) {
                    result.error("VPN_CONSENT", error.message, null)
                }
            }
            "stopVpn" -> {
                val session = call.argument<Number>("session")?.toLong() ?: -1L
                val stopProxy = call.argument<Boolean>("stopProxy") == true
                worker { ArcadiaPlusVpnService.stopVpnFromOutside(context, session, stopProxy) }
            }
            "vpnStatus" -> {
                val resume = call.argument<Boolean>("resume") == true
                worker {
                    if (resume && !hasOtherVpn(context) && RootBackend.session(context).canStartVpn()) {
                        ArcadiaPlusVpnService.awaitReady(context)
                    }
                    ArcadiaPlusVpnService.snapshot(includeFingerprint = resume)
                }
            }
            "confirmVpnStarted" -> {
                val fd = call.argument<Int>("fd") ?: -1
                val session = call.argument<Number>("session")?.toLong() ?: -1L
                worker { ArcadiaPlusVpnService.confirmStarted(fd, session) }
            }
            "setProxyMode" -> {
                val mode = when (call.argument<String>("mode")) {
                    "global" -> ArcadiaPlusVpnService.ProxyMode.GLOBAL
                    "direct" -> ArcadiaPlusVpnService.ProxyMode.DIRECT
                    else -> ArcadiaPlusVpnService.ProxyMode.RULE
                }
                ArcadiaPlusVpnService.setProxyMode(mode)
                result.success(true)
            }
            "installGeoIpAsset" -> worker {
                GeoIpAsset.install(java.io.File(context.applicationInfo.sourceDir), context.filesDir)
            }
            "getNativeLibraryInfo" -> result.success(ArcadiaPlusVpnService.getLibraryInfo(context))
            "isNativeLibraryLoaded" -> result.success(ArcadiaPlusVpnService.isLibraryLoaded)
            "preparePhysicalDns" -> worker {
                ArcadiaPlusVpnService.updateUncapturedNetwork(context)
                null
            }
            "resolveProbeHost", "resolveMaintenanceHost" -> {
                val host = call.argument<String>("host")
                val dns = call.argument<String>("dns")
                val maintenance = call.method == "resolveMaintenanceHost"
                worker {
                    if (host.isNullOrEmpty() || host.length > 253 || dns.isNullOrEmpty() ||
                        ArcadiaPlusVpnService.transitioning) return@worker null
                    if (ArcadiaPlusVpnService.isRunning) {
                        if (!maintenance || !ArcadiaPlusVpnService.protectDns) return@worker null
                        val manager = context.getSystemService(ConnectivityManager::class.java)
                        val network = manager.activeNetwork ?: return@worker null
                        if (manager.getNetworkCapabilities(network)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) != true ||
                            manager.getLinkProperties(network)?.dnsServers?.none { it.hostAddress == "198.18.0.2" } != false) {
                            return@worker null
                        }
                        val addresses = network.getAllByName(host)
                        if (!ArcadiaPlusVpnService.connected || network != manager.activeNetwork) return@worker null
                        return@worker addresses.joinToString(",") { it.hostAddress.orEmpty() }
                    }
                    if (!maintenance && RootBackend.hasResources() == true) return@worker null
                    try {
                        ArcadiaPlusVpnService.nativeResolveProbeHost(host, dns)
                    } catch (_: LinkageError) { null }
                }
            }
            "rootStatus" -> rootWorker {
                val status = RootBackend.session(context).status()
                if (status["active"] == true) status + ("fingerprint" to ArcadiaPlusVpnService.nativeConfigFingerprint()) else status
            }
            "rootCapability" -> rootWorker { rootCapture(context, owner, activate = false) }
            "startRootBackend" -> rootWorker { rootCapture(context, owner, activate = true, protectDns = call.argument<Boolean>("protectDns") == true) }
            "stopRootBackend" -> rootWorker { RootBackend.session(context).stop() }
            else -> activity?.handleUiCall(call, result) ?: result.notImplemented()
        }
    }
}
