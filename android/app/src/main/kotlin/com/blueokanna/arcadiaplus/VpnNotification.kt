package com.blueokanna.arcadiaplus

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.text.format.Formatter
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import java.net.Inet4Address
import java.net.Inet6Address
import java.net.NetworkInterface
import java.net.SocketException
import java.util.UUID

internal class VpnNotification(private val context: Context, private val counters: () -> LongArray?,
                               private val stop: () -> Unit) {
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val network = context.getSystemService(ConnectivityManager::class.java)
    private val power = context.getSystemService(PowerManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var active = false
    private var closed = false
    private var sampledAt = 0L
    private var previous: LongArray? = null
    private var last: Content? = null
    private var ipv4: String? = null
    private var ipv6: String? = null
    private var addressNetwork: Network? = null
    private val poll = Runnable { refresh() }
    // PendingIntent identity ignores extras. Bind the receiver and action to
    // this service instance, including across process restarts.
    private val stopAction = "${context.packageName}.STOP_VPN.${UUID.randomUUID()}"
    private val screen = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (closed) return
            if (intent.action == stopAction) return stop()
            previous = null
            refresh()
        }
    }
    private val links = object : ConnectivityManager.NetworkCallback() {
        override fun onLinkPropertiesChanged(n: Network, props: LinkProperties) {
            if (network.getNetworkCapabilities(n)?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) != true) return
            val ips = props.linkAddresses.map { it.address }.toMutableList()
            // Some mobile networks omit an assigned address from LinkProperties.
            // Only consult the interface belonging to this physical network.
            val iface = props.interfaceName
            if (iface != null) {
                try {
                    NetworkInterface.getByName(iface)?.inetAddresses?.let { ips.addAll(it.toList()) }
                } catch (_: SocketException) { /* The interface may have just disappeared. */ }
            }
            val usable = ips.filterNot { it.isLoopbackAddress || it.isLinkLocalAddress || it.isAnyLocalAddress }
            main.post {
                if (closed || n != network.activeNetwork) return@post
                addressNetwork = n
                ipv4 = usable.filterIsInstance<Inet4Address>().firstOrNull()?.hostAddress
                ipv6 = usable.filterIsInstance<Inet6Address>().firstOrNull()?.hostAddress?.substringBefore('%')
                refresh()
            }
        }
        override fun onLost(n: Network) {
            main.post {
                if (!closed && addressNetwork == n) {
                    addressNetwork = null
                    ipv4 = null
                    ipv6 = null
                    refresh()
                }
            }
        }
    }

    private data class Content(val mode: Int, val line: String, val detail: String)

    init {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(NotificationChannel(ArcadiaPlusVpnService.NOTIFICATION_CHANNEL_ID,
                context.getString(R.string.vpn_channel), NotificationManager.IMPORTANCE_LOW).apply {
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_SECRET
            })
        }
        ContextCompat.registerReceiver(context, screen, IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(stopAction)
        }, ContextCompat.RECEIVER_NOT_EXPORTED)
        network.registerDefaultNetworkCallback(links)
    }

    fun starting(): Notification = build(Content(0, context.getString(R.string.vpn_changing), ""))

    fun connected() = main.post {
        if (!closed && ArcadiaPlusVpnService.connected) { active = true; refresh() }
    }

    private fun refresh() {
        main.removeCallbacks(poll)
        if (!active || closed || !ArcadiaPlusVpnService.connected) return
        if (last != null && !power.isInteractive) return
        val now = SystemClock.elapsedRealtime()
        val totals = counters()
        val old = previous
        val elapsed = now - sampledAt
        fun amount(n: Long) = Formatter.formatShortFileSize(context, n)
        fun rate(i: Int): String {
            if (totals == null || old == null || elapsed <= 0 || totals[i] < old[i]) return "—"
            return amount(((totals[i] - old[i]) * (1000.0 / elapsed)).toLong()) + "/s"
        }
        val mode = when (ArcadiaPlusVpnService.proxyMode) {
            ArcadiaPlusVpnService.ProxyMode.RULE -> R.string.vpn_rule
            ArcadiaPlusVpnService.ProxyMode.GLOBAL -> R.string.vpn_global
            ArcadiaPlusVpnService.ProxyMode.DIRECT -> R.string.vpn_direct
        }
        val line = "↑ ${rate(0)}   ↓ ${rate(1)}"
        val detail = buildList {
            add(line)
            if (totals != null) add(context.getString(R.string.vpn_total, "↑ ${amount(totals[0])}   ↓ ${amount(totals[1])}"))
            add(context.getString(R.string.vpn_network_address, "IPv4", ipv4 ?: "—"))
            add(context.getString(R.string.vpn_network_address, "IPv6", ipv6 ?: "—"))
        }.joinToString("\n")
        previous = totals
        sampledAt = now
        val content = Content(mode, line, detail)
        if (content != last) {
            manager.notify(ArcadiaPlusVpnService.NOTIFICATION_ID, build(content))
            last = content
        }
        if (power.isInteractive) main.postDelayed(poll, 2500)
    }

    private fun build(content: Content): Notification {
        val flags = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP), flags)
        return NotificationCompat.Builder(context, ArcadiaPlusVpnService.NOTIFICATION_CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_arcadia).setContentTitle("ArcadiaPlus")
            .setContentText(content.line).setContentIntent(open).setOnlyAlertOnce(true)
            .setOngoing(true).setShowWhen(false).setSilent(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setCategory(NotificationCompat.CATEGORY_SERVICE).setVisibility(NotificationCompat.VISIBILITY_SECRET)
            .apply {
                if (Build.VERSION.SDK_INT >= 36) addExtras(Bundle().apply {
                    putBoolean("android.requestPromotedOngoing", true)
                })
                if (content.mode != 0) {
                    val disconnect = PendingIntent.getBroadcast(context, 1,
                        Intent(stopAction).setPackage(context.packageName), PendingIntent.FLAG_IMMUTABLE)
                    setSubText(context.getString(content.mode))
                    setStyle(NotificationCompat.BigTextStyle().bigText(content.detail))
                    addAction(android.R.drawable.ic_menu_close_clear_cancel, context.getString(R.string.vpn_stop), disconnect)
                }
            }.build()
    }

    fun close() {
        closed = true
        main.removeCallbacksAndMessages(null)
        context.unregisterReceiver(screen)
        network.unregisterNetworkCallback(links)
    }
}
