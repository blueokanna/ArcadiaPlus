package com.blueokanna.arcadiaplus

import java.util.concurrent.atomic.AtomicReference

internal data class PhysicalRoute(
    val handle: Long,
    val iface: String?,
    val addresses: Set<String>,
    val dns: List<String>,
    val gateways: Set<String?>,
)

/** Serialize the startup read, link callbacks and shutdown for the single
 * process-wide resolver. Never let a previous service clear its successor. */
internal class PhysicalRoutePublisher {
    private class Session(val token: Any) {
        var observed = false
        var published = false
        var previous: PhysicalRoute? = null
    }
    private val owner = AtomicReference<Session?>()

    // onCreate runs on the main thread. Only workers wait for a pending JNI
    // write, and its result belongs exclusively to the captured session.
    fun attach(token: Any) = owner.set(Session(token))

    @Synchronized fun update(
        token: Any, route: PhysicalRoute?, initial: Boolean, send: (String) -> Boolean,
    ): Boolean {
        val session = owner.get() ?: return true
        if (token !== session.token || (initial && session.observed) ||
            (session.published && session.previous == route)) return true
        session.observed = true
        // On delivery failure JNI revokes the old snapshot. Retry even if the
        // next route equals the last one that was successfully published.
        session.published = send(route?.dns.orEmpty().take(16).joinToString(","))
        session.previous = route
        return session.published
    }

    @Synchronized fun detach(token: Any, send: (String) -> Unit) {
        val session = owner.get() ?: return
        if (token !== session.token || !owner.compareAndSet(session, null)) return
        send("")
    }
}

/** Owned by the observer thread. A null read must leave the network pending
 * until either a later read succeeds or onLost removes it. */
internal class PhysicalLinks<N : Any> {
    private val available = mutableSetOf<N>()
    private val links = mutableMapOf<N, PhysicalRoute>()
    private val validated = mutableSetOf<N>()
    private val transports = mutableMapOf<N, Set<Int>>()

    val hasCandidates: Boolean get() = available.isNotEmpty()
    fun available(network: N): Boolean = available.add(network)

    fun capabilities(network: N, types: Set<Int>, valid: Boolean): Boolean {
        available.add(network)
        val update = if (valid) validated.add(network) else validated.remove(network)
        return transports.put(network, types) != types || update
    }

    fun link(network: N, route: PhysicalRoute): Boolean {
        available.add(network)
        return links.put(network, route) != route
    }

    fun lost(network: N): Boolean {
        validated.remove(network)
        transports.remove(network)
        links.remove(network)
        return available.remove(network)
    }

    fun readMissing(caps: (N) -> Pair<Set<Int>, Boolean>?, props: (N) -> PhysicalRoute?) {
        for (network in available) {
            if (network !in transports) {
                caps(network)?.let { (types, valid) -> capabilities(network, types, valid) }
            }
            if (network !in links) props(network)?.let { link(network, it) }
        }
    }

    fun select(active: N, vpnTransports: Set<Int>?): N? {
        if (vpnTransports == null) return active.takeIf { it in links && it in transports }
        if (available.any { it !in transports }) return null
        return physicalUnderlay(vpnTransports, links.keys, transports, validated)
    }
}

/** Pick one physical network when Android reports the VPN as the default. */
internal fun <N : Any> physicalUnderlay(
    vpnTransports: Set<Int>,
    links: Set<N>,
    transports: Map<N, Set<Int>>,
    validated: Set<N>,
): N? {
    // A link still awaiting its capabilities may be the real default. Wait
    // for that callback before inferring a route from the other candidates.
    if (links.any { it !in transports }) return null
    // On API 26+ capabilities may precede LinkProperties. Do not select an
    // old link during the interval before a possible replacement is ready.
    if (transports.any { (network, types) ->
            network !in links && (vpnTransports.isEmpty() || types.any { it in vpnTransports })
        }) return null
    if (vpnTransports.isEmpty()) return links.singleOrNull()
    val candidates = links.filter { network ->
        transports.getValue(network).any { it in vpnTransports }
    }
    return candidates.singleOrNull() ?: candidates.singleOrNull { it in validated }
}
