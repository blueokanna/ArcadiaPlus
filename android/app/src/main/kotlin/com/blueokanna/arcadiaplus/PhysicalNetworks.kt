package com.blueokanna.arcadiaplus

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.HandlerThread
import android.util.Log

/** The system default network can stay on the VPN throughout a Wi-Fi handover.
 * Observe the physical transports and collapse the burst of link callbacks. */
internal class PhysicalNetworks private constructor(
    private val manager: ConnectivityManager,
    private val changed: (PhysicalRoute?) -> Boolean,
) : AutoCloseable {
    private val thread = HandlerThread("arcadia-physical-networks").apply { start() }
    private val handler = Handler(thread.looper)
    private val links = PhysicalLinks<Network>()
    private var scheduled = false
    private var defaultRegistered = false
    private var retries = 0

    private fun snapshot(network: Network, props: LinkProperties) = PhysicalRoute(
        network.networkHandle,
        props.interfaceName,
        props.linkAddresses.map { "${it.address.hostAddress}/${it.prefixLength}" }.toSet(),
        props.dnsServers.mapNotNull { it.hostAddress },
        props.routes.filter { it.isDefaultRoute }.map { it.gateway?.hostAddress }.toSet(),
    )

    // Called on the VPN startup worker, before establish(). Never inspect a
    // tunnel's LinkProperties or borrow DNS from a different active network.
    fun initialRoute(): PhysicalRoute? {
        return try {
            val network = manager.activeNetwork ?: return null
            val caps = manager.getNetworkCapabilities(network) ?: return null
            if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) ||
                !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) return null
            val props = manager.getLinkProperties(network) ?: return null
            if (network == manager.activeNetwork) snapshot(network, props) else null
        } catch (_: RuntimeException) { null }
    }

    // If the VPN obscures the default route, never combine DNS from two links.
    private fun physicalDefault(): PhysicalRoute? {
        // API 24–25 may only send onAvailable. Read missing attributes on
        // the worker, outside the callback, and keep null reads retryable.
        links.readMissing(
            { network -> manager.getNetworkCapabilities(network)?.let {
                physicalTransports(it) to it.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
            } },
            { network -> manager.getLinkProperties(network)?.let { snapshot(network, it) } },
        )
        val active = manager.activeNetwork ?: return null
        val capabilities = manager.getNetworkCapabilities(active) ?: return null
        val vpn = capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
        val vpnTypes = if (vpn) physicalTransports(capabilities) else null
        val selected = links.select(active, vpnTypes) ?: return null
        // A lost network can still be in the callback queue. Recheck its
        // capabilities and the default before publishing a cached link.
        val caps = manager.getNetworkCapabilities(selected) ?: return null
        val props = manager.getLinkProperties(selected) ?: return null
        links.capabilities(selected, physicalTransports(caps), caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED))
        return if (
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                active == manager.activeNetwork && links.select(active, vpnTypes) == selected &&
                (!vpn || manager.getNetworkCapabilities(active)?.let { physicalTransports(it) } == vpnTypes)
        ) snapshot(selected, props) else null
    }

    private val publish = Runnable { publishRoute() }

    private fun publishRoute() {
        scheduled = false
        val active = try { physicalDefault() } catch (_: RuntimeException) { null }
        val delivered = changed(active)
        if ((!delivered || (active == null && links.hasCandidates)) && retries < 3) {
            // A transient binder failure need not produce another callback.
            handler.postDelayed(publish, 500L shl retries++)
        }
    }

    private fun schedule() {
        retries = 0
        // A burst of capability updates must not postpone a lost link forever.
        if (scheduled) return
        handler.removeCallbacks(publish)
        scheduled = true
        handler.postDelayed(publish, 250L)
    }

    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            handler.post { if (links.available(network)) schedule() }
        }

        override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
            val valid = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
            val types = physicalTransports(caps)
            handler.post { if (links.capabilities(network, types, valid)) schedule() }
        }

        override fun onLinkPropertiesChanged(network: Network, props: LinkProperties) {
            val link = snapshot(network, props)
            handler.post { if (links.link(network, link)) schedule() }
        }

        override fun onLost(network: Network) {
            handler.post { if (links.lost(network)) schedule() }
        }
    }

    private val defaultCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) { handler.post { schedule() } }
        override fun onLost(network: Network) { handler.post { schedule() } }
        override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
            handler.post { schedule() }
        }
    }

    override fun close() {
        if (defaultRegistered) {
            try { manager.unregisterNetworkCallback(defaultCallback) }
            catch (e: RuntimeException) { Log.w(TAG, "Cannot unregister default route observer", e) }
        }
        try {
            manager.unregisterNetworkCallback(callback)
        } catch (e: RuntimeException) {
            Log.w(TAG, "Could not unregister physical network observer", e)
        } finally {
            handler.removeCallbacksAndMessages(null)
            thread.quitSafely()
        }
    }

    companion object {
        private const val TAG = "ArcadiaNetworks"
        private fun physicalTransports(caps: NetworkCapabilities): Set<Int> = setOf(
            NetworkCapabilities.TRANSPORT_WIFI,
            NetworkCapabilities.TRANSPORT_CELLULAR,
            NetworkCapabilities.TRANSPORT_ETHERNET,
            NetworkCapabilities.TRANSPORT_BLUETOOTH,
        ).filterTo(mutableSetOf()) { caps.hasTransport(it) }

        fun watch(context: Context, changed: (PhysicalRoute?) -> Boolean): PhysicalNetworks? {
            val manager = context.getSystemService(ConnectivityManager::class.java) ?: return null
            val request = NetworkRequest.Builder()
                .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                .build()
            val monitor = PhysicalNetworks(manager, changed)
            return try {
                monitor.handler.post { monitor.schedule() }
                manager.registerNetworkCallback(request, monitor.callback)
                try {
                    manager.registerDefaultNetworkCallback(monitor.defaultCallback)
                    monitor.defaultRegistered = true
                } catch (e: RuntimeException) {
                    Log.w(TAG, "Default route events unavailable", e)
                }
                monitor
            } catch (e: RuntimeException) {
                monitor.thread.quit()
                Log.w(TAG, "Physical network events unavailable", e)
                null
            }
        }
    }
}
