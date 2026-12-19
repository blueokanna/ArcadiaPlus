package com.blueokanna.arcadiaplus

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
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
    private var activity: MainActivity? = null
    private var ready = false
    private var jobs = 0
    private val queued = mutableListOf<() -> Unit>()

    fun attach(host: MainActivity): FlutterEngine {
        activity = host
        val result = obtain(host, background = false)
        if (ready) commands?.invokeMethod("showUi", null)
        return result
    }

    fun detach(host: MainActivity) {
        if (activity === host) activity = null
        releaseIfIdle()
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
            val dispatch = {
                commands!!.invokeMethod(command, null, object : MethodChannel.Result {
                    override fun success(result: Any?) = complete(result == true)
                    override fun error(code: String, message: String?, details: Any?) = complete(false)
                    override fun notImplemented() = complete(false)
                })
            }
            if (ready) dispatch() else queued.add(dispatch)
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
        commands = MethodChannel(messenger, "com.arcadiaplus/runtime").also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "ready") {
                    ready = true
                    result.success(activity != null)
                    queued.toList().also { queued.clear() }.forEach { it() }
                } else result.notImplemented()
            }
        }
        val entry = if (background) DartEntrypoint(
            FlutterInjector.instance().flutterLoader().findAppBundlePath(), "androidServiceMain"
        ) else DartEntrypoint.createDefault()
        next.dartExecutor.executeDartEntrypoint(entry)
        return next
    }

    private fun releaseIfIdle() {
        // FlutterActivity must detach its view and plugins before engine destruction.
        main.post {
            if (activity == null && jobs == 0) {
                platform?.setMethodCallHandler(null)
                commands?.setMethodCallHandler(null)
                platform = null
                commands = null
                ready = false
                engine?.destroy()
                engine = null
            }
        }
    }

    fun publishVpnState() {
        main.post {
            if (ready) platform?.invokeMethod("vpnStatusChanged", mapOf(
                "isRunning" to ArcadiaPlusVpnService.connected,
                "fd" to ArcadiaPlusVpnService.vpnFd,
            ))
        }
    }

    private fun hasOtherVpn(context: Context): Boolean {
        val connectivity = context.getSystemService(ConnectivityManager::class.java)
        val active = connectivity.getNetworkCapabilities(connectivity.activeNetwork)
        return !ArcadiaPlusVpnService.isRunning &&
            active?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
    }

    private fun rootCapture(context: Context, activate: Boolean): Map<String, Any> {
        val session = RootBackend.session(context)
        return synchronized(session) {
            val blocked = when {
                activate && (ArcadiaPlusVpnService.isRunning || ArcadiaPlusVpnService.transitioning) ->
                    "Android VPN has not stopped"
                hasOtherVpn(context) -> "Another VPN is active on this device"
                else -> null
            }
            if (blocked == null) {
                if (activate) session.start() else session.probe()
            } else {
                session.status() + mapOf(
                    "ready" to false, "active" to false, "tcpRedirect" to false,
                    "cleanupPending" to session.hasResources(), "reason" to blocked,
                )
            }
        }
    }

    private fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        fun worker(block: () -> Any?) {
            scope.launch {
                try { result.success(withContext(Dispatchers.IO) { block() }) }
                catch (error: Exception) { result.error("VPN_SERVICE", error.message, null) }
            }
        }
        fun rootWorker(block: () -> Any?) = worker {
            val busy = RootBackend.hasResources()
            val status = block()
            if (busy != RootBackend.hasResources()) {
                context.sendBroadcast(Intent(ArcadiaPlusTileService.ACTION_STATE_CHANGED).setPackage(context.packageName))
            }
            status
        }
        when (call.method) {
            "startVpn" -> {
                val mode = call.argument<String>("mode") ?: "rule"
                val lan = call.argument<Boolean>("allowLan") ?: true
                fun establish() = worker {
                    val fd = ArcadiaPlusVpnService.startVpnAndGetFd(context, mode, lan)
                    mapOf("success" to (fd >= 0), "fd" to fd, "mode" to mode)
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
            "stopVpn" -> worker { ArcadiaPlusVpnService.stopVpnFromOutside(context) }
            "vpnStatus" -> {
                val resume = call.argument<Boolean>("resume") == true
                worker {
                    if (resume && RootBackend.session(context).canStartVpn()) {
                        ArcadiaPlusVpnService.awaitReady(context)
                    }
                    ArcadiaPlusVpnService.snapshot(includeFingerprint = resume)
                }
            }
            "confirmVpnStarted" -> {
                val fd = call.argument<Int>("fd") ?: -1
                worker { ArcadiaPlusVpnService.confirmStarted(fd) }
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
            "rootStatus" -> rootWorker { RootBackend.session(context).status() }
            "rootCapability" -> rootWorker { rootCapture(context, activate = false) }
            "startRootBackend" -> rootWorker { rootCapture(context, activate = true) }
            "stopRootBackend" -> rootWorker { RootBackend.session(context).stop() }
            else -> activity?.handleUiCall(call, result) ?: result.notImplemented()
        }
    }
}
