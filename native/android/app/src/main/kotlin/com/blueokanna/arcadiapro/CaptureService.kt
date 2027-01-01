package com.blueokanna.arcadiapro

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.util.Log
import androidx.core.content.ContextCompat
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

internal class CaptureService : VpnService() {
    enum class State { Off, Starting, Active, Stopping, Failed }

    companion object {
        private const val CHANNEL = "network_capture"
        private const val NOTIFICATION = 1
        private const val STOP = "com.blueokanna.arcadiapro.DISCONNECT_VPN"
        private const val MTU = "mtu"
        private val worker by lazy {
            ThreadPoolExecutor(0, 1, 1, TimeUnit.SECONDS, LinkedBlockingQueue()) { task ->
                Thread(task, "arcadiapro-vpn")
            }
        }

        var state = State.Off
            private set
        var onChange: (() -> Unit)? = null
        private var service: CaptureService? = null

        fun connect(context: Context, mtu: Int) {
            if (state != State.Off && state != State.Failed) return
            publishState(State.Starting)
            try {
                val intent = Intent(context, CaptureService::class.java).putExtra(MTU, mtu)
                ContextCompat.startForegroundService(context, intent)
            } catch (error: RuntimeException) {
                Log.w("ArcadiaPro", "Starting VPN service", error)
                publishState(State.Failed)
            }
        }

        fun disconnect(context: Context) {
            if (state != State.Starting && state != State.Active) return
            val current = service
            if (current == null) {
                context.stopService(Intent(context, CaptureService::class.java))
                publishState(State.Off)
            } else {
                current.stopTunnel()
            }
        }

        private fun publishState(value: State) {
            if (state == value) return
            state = value
            onChange?.invoke()
        }

        init { System.loadLibrary("arcadia_native") }
    }

    private val main = Handler(Looper.getMainLooper())
    private val closing = AtomicBoolean(false)
    private var started = false
    private var failed = false
    // The worker keeps the descriptor open until Corduit has stopped reading its duplicate.
    private var tunnel: ParcelFileDescriptor? = null
    private var bridge = false

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            stopTunnel()
        } else if (!started && state == State.Starting) {
            started = true
            closing.set(false)
            failed = false
            service = this
            val mtu = intent?.getIntExtra(MTU, 0) ?: 0
            try {
                startForeground(NOTIFICATION, notification(false))
                worker.execute { startTunnel(mtu) }
            } catch (error: RuntimeException) {
                Log.w("ArcadiaPro", "Starting foreground VPN", error)
                failed = true
                stopTunnel()
            }
        } else if (!started) {
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onRevoke() {
        main.post { stopTunnel() }
    }

    override fun onDestroy() {
        if (service === this) stopTunnel()
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    private fun stopTunnel() {
        if (!closing.compareAndSet(false, true)) return
        if (service !== this) {
            stopSelf()
            return
        }
        publishState(State.Stopping)
        // Android keeps the service bound while its VPN interface is open.
        worker.execute {
            val stopped = !bridge || runCatching { nativeStopPackets() }.getOrDefault(false)
            val closed = runCatching { tunnel?.close() }.isSuccess
            bridge = false
            tunnel = null
            main.post {
                started = false
                service = null
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                publishState(if (stopped && closed && !failed) State.Off else State.Failed)
            }
        }
    }

    private fun startTunnel(mtu: Int) {
        val result = runCatching {
            if (closing.get()) return
            check(mtu >= 1280)
            bridge = true
            check(nativeInitBridge()) { "Could not initialize socket protection" }
            val descriptor = Builder()
                .setSession("ArcadiaPro")
                .setMtu(mtu)
                .addAddress("198.18.0.1", 16)
                .addAddress("fd7a:115c:a1e0::1", 126)
                .addRoute("0.0.0.0", 0)
                .addRoute("::", 0)
                .addDnsServer("198.18.0.2")
                .addDisallowedApplication(packageName)
                .establish()
                ?: error("Android did not establish the VPN")
            tunnel = descriptor
            if (closing.get()) return
            check(nativeStartPackets(descriptor.fd)) { "Could not start the VPN packet reader" }
        }
        main.post {
            if (closing.get()) return@post
            if (result.isSuccess) {
                getSystemService(NotificationManager::class.java).notify(NOTIFICATION, notification(true))
                publishState(State.Active)
            } else {
                Log.w("ArcadiaPro", "Starting VPN packet processing", result.exceptionOrNull())
                failed = true
                stopTunnel()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun notification(active: Boolean): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        val chinese = resources.configuration.locales[0].language == "zh"
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            val name = if (chinese) "VPN 代理" else "VPN proxy"
            manager.createNotificationChannel(NotificationChannel(CHANNEL, name, NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(this, CHANNEL)
        } else {
            Notification.Builder(this)
        }
        val open = PendingIntent.getActivity(this, 0, Intent(this, HostActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(this, 0, Intent(this, CaptureService::class.java).setAction(STOP), PendingIntent.FLAG_IMMUTABLE)
        val status = if (active) {
            if (chinese) "VPN 已连接" else "VPN connected"
        } else {
            if (chinese) "正在连接 VPN…" else "Connecting VPN…"
        }
        return builder.setSmallIcon(R.drawable.ic_arcadia)
            .setContentTitle("ArcadiaPro")
            .setContentText(status)
            .setContentIntent(open)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, if (chinese) "断开" else "Disconnect", stop).build())
            .build()
    }

    private external fun nativeInitBridge(): Boolean
    private external fun nativeStartPackets(fd: Int): Boolean
    private external fun nativeStopPackets(): Boolean
}
