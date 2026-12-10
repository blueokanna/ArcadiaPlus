package com.blueokanna.arcadiaplus

import android.content.Context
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

    private fun handle(context: Context, call: MethodCall, result: MethodChannel.Result) {
        fun worker(block: () -> Any?) {
            scope.launch {
                try { result.success(withContext(Dispatchers.IO) { block() }) }
                catch (error: Exception) { result.error("VPN_SERVICE", error.message, null) }
            }
        }
        when (call.method) {
            "startVpn" -> {
                if (VpnService.prepare(context) != null) {
                    activity?.handleUiCall(call, result)
                        ?: result.error("VPN_CONSENT", "VPN authorization required", null)
                    return
                }
                val mode = call.argument<String>("mode") ?: "rule"
                val lan = call.argument<Boolean>("allowLan") ?: true
                worker {
                    val fd = ArcadiaPlusVpnService.startVpnAndGetFd(context, mode, lan)
                    mapOf("success" to (fd >= 0), "fd" to fd, "mode" to mode)
                }
            }
            "stopVpn" -> worker { ArcadiaPlusVpnService.stopVpnFromOutside(context); true }
            "resetVpnState" -> worker { ArcadiaPlusVpnService.resetAllState(); true }
            "awaitVpnReady" -> worker { ArcadiaPlusVpnService.awaitReady(context) }
            "confirmVpnStarted" -> worker { ArcadiaPlusVpnService.confirmStarted() }
            "configFingerprint" -> worker { ArcadiaPlusVpnService.configFingerprint() }
            "isVpnRunning" -> result.success(ArcadiaPlusVpnService.connected)
            "isOtherVpnActive" -> {
                val connectivity = context.getSystemService(ConnectivityManager::class.java)
                val active = connectivity.getNetworkCapabilities(connectivity.activeNetwork)
                result.success(!ArcadiaPlusVpnService.isRunning &&
                    active?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true)
            }
            "getVpnFd" -> result.success(ArcadiaPlusVpnService.vpnFd)
            "getProxyMode" -> result.success(ArcadiaPlusVpnService.proxyMode.name.lowercase())
            "setProxyMode" -> {
                val mode = when (call.argument<String>("mode")) {
                    "global" -> ArcadiaPlusVpnService.ProxyMode.GLOBAL
                    "direct" -> ArcadiaPlusVpnService.ProxyMode.DIRECT
                    else -> ArcadiaPlusVpnService.ProxyMode.RULE
                }
                ArcadiaPlusVpnService.setProxyMode(mode)
                result.success(true)
            }
            "getNativeLibraryInfo" -> result.success(ArcadiaPlusVpnService.getLibraryInfo(context))
            "isNativeLibraryLoaded" -> result.success(ArcadiaPlusVpnService.isLibraryLoaded)
            else -> activity?.handleUiCall(call, result) ?: result.notImplemented()
        }
    }
}
