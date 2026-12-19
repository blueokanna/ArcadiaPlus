package com.blueokanna.arcadiaplus

/** Serializes listener ownership and firewall changes across Android worker threads. */
internal class RootSession(
    uid: Int,
    private val findSu: () -> String?,
    private val binaries: () -> List<String>,
    private val execute: (String, String) -> String?,
    private val acquireForeground: () -> Boolean,
    private val releaseForeground: () -> Unit,
    private val startListener: () -> Int,
    private val stopListener: () -> Boolean,
    private val savePendingBinary: (String?) -> Boolean,
    pendingBinary: String? = null,
) {
    init { require(uid > 0) }

    private val chain = "ARCPLUS_$uid"
    private val testChain = "ARCPLUS_TEST_$uid"
    private val owner = "-m owner --uid-owner $uid -j RETURN"
    private val local = "-m addrtype --dst-type LOCAL -j RETURN"
    private val newTcp = "-p tcp -m conntrack --ctstate NEW"
    private val jump = "$newTcp -j $chain"
    private val legacyOwner = "-m owner --uid-owner $uid $newTcp -j RETURN"
    private var resources: Firewall? = null
    @Volatile private var pendingBinary = pendingBinary
    private var port: Int? = null
    private var foreground = false
    private var installed = false
    private var ready = false
    private var reason: String? = pendingBinary?.let { "A previous root session needs cleanup" }

    // Quick Settings reads this on the main thread. Never wait for su there.
    fun hasResources() = pendingBinary != null

    @Synchronized
    fun canStartVpn() = !hasResources()

    @Synchronized
    fun stopProxyIfIdle(stopProxy: () -> Unit) {
        if (!hasResources()) stopProxy()
    }

    @Synchronized
    fun status(): Map<String, Any> = buildMap {
        put("ready", ready)
        put("active", installed && ready)
        put("cleanupPending", hasResources() && !(installed && ready))
        put("tcpRedirect", ready)
        put("ipv6", false)
        put("firewall", "iptables")
        reason?.let { put("reason", it) }
        port?.let { put("port", it) }
    }

    private fun report(available: Boolean, message: String? = null): Map<String, Any> {
        ready = available
        reason = message
        return status()
    }

    @Synchronized
    fun probe() = prepare(activate = false)

    @Synchronized
    fun start() = prepare(activate = true)

    private fun prepare(activate: Boolean): Map<String, Any> {
        val current = resources
        if (current != null && installed) {
            val verified = current.authorized() && current.matches(checkNotNull(port))
            return if (verified) report(true) else report(false, "Cannot verify the running root session")
        }
        if (hasResources()) return status()
        val su = findSu() ?: return report(false, "su executable not found")
        if (execute(su, "id -u")?.trim() != "0") return report(false, "su did not provide UID 0")
        for (binary in binaries()) {
            val firewall = Firewall(su, binary)
            val listing = firewall.list() ?: continue
            if (firewall.exists(listing, chain)) {
                pendingBinary = binary
                resources = firewall
                if (!release()) return status()
            }
            if (firewall.exists(listing, testChain) && !firewall.drop(testChain)) {
                return report(false, "Cannot remove the stale probe chain")
            }
            if (!activate) {
                when (firewall.probe()) {
                    true -> return report(true)
                    false -> continue
                    null -> return report(false, "Cannot remove the probe chain")
                }
            }
            // Commit before changing the firewall. A killed process cannot run finally blocks.
            if (!savePendingBinary(binary)) return report(false, "Cannot record root cleanup state")
            pendingBinary = binary
            foreground = acquireForeground()
            if (!foreground) {
                if (!release()) return status()
                return report(false, "Android did not start the foreground TCP proxy service")
            }
            val bound = startListener()
            if (bound !in 1..65535) {
                if (!release()) return status()
                return report(false, "Corduit transparent listener failed")
            }
            port = bound
            resources = firewall
            if (firewall.install(bound)) {
                installed = true
                return report(true)
            }
            if (!release()) return status()
        }
        return report(false, if (activate) "Cannot install iptables nat rules" else "Cannot verify iptables nat rules")
    }

    @Synchronized
    fun stop(): Map<String, Any> {
        val saved = pendingBinary ?: return status()
        if (resources == null && port == null) {
            val su = findSu() ?: return report(false, "su executable not found")
            val binary = binaries().firstOrNull { it == saved }
                ?: return report(false, "The original iptables executable is unavailable")
            val firewall = Firewall(su, binary)
            if (!firewall.authorized()) return report(false, "su did not provide UID 0")
            resources = firewall
        }
        return if (release()) report(ready) else status()
    }

    private fun release(): Boolean {
        installed = false
        // Leave the listener alive if traffic might still be redirected to its port.
        if (resources?.cleanup() == false) {
            report(false, "iptables cleanup failed")
            return false
        }
        resources = null
        if (port != null && !stopListener()) {
            report(false, "Corduit transparent listener did not stop")
            return false
        }
        port = null
        if (foreground) {
            releaseForeground()
            foreground = false
        }
        if (!savePendingBinary(null)) {
            report(false, "Cannot clear root cleanup state")
            return false
        }
        pendingBinary = null
        return true
    }

    private inner class Firewall(val su: String, val binary: String) {
        fun authorized() = execute(su, "id -u")?.trim() == "0"
        private fun run(args: String) = execute(su, "$binary -t nat $args")
        private fun ok(args: String) = run(args) != null
        fun list() = run("-S")?.takeIf { table -> table.lineSequence().any { it.startsWith("-P OUTPUT ") } }
        fun exists(table: String, name: String) = table.lineSequence().any { it == "-N $name" }
        fun drop(name: String) = ok("-F $name") && ok("-X $name")

        private fun redirect(port: Int) = "-p tcp -j REDIRECT --to-ports $port"
        private fun populate(name: String, port: Int) =
            ok("-A $name $owner") && ok("-A $name $local") && ok("-A $name ${redirect(port)}")

        fun probe(): Boolean? {
            // The test chain must never be reachable from OUTPUT, even briefly.
            if (!ok("-N $testChain")) return false
            val verified = ok("-A $testChain $newTcp -j RETURN") && populate(testChain, 1) &&
                ok("-C $testChain $newTcp -j RETURN") && ok("-C $testChain ${redirect(1)}")
            return if (drop(testChain)) verified else null
        }

        fun install(port: Int) = ok("-N $chain") && populate(chain, port) &&
            ok("-I OUTPUT 1 $jump") && matches(port)

        fun matches(port: Int) = ok("-C OUTPUT $jump") && ok("-C $chain $owner") &&
            ok("-C $chain $local") && ok("-C $chain ${redirect(port)}")

        fun cleanup(): Boolean {
            val table = list() ?: return false
            if (!exists(table, chain)) return true
            val jumps = table.lineSequence().count { it.startsWith("-A OUTPUT ") && it.endsWith(" -j $chain") }
            if (jumps > 64) return false
            repeat(jumps) { if (!ok("-D OUTPUT $jump")) return false }
            // Older builds placed the owner exemption directly before the jump.
            if (jumps > 0 && !table.lineSequence().any { it.startsWith("-A $chain ") && it.contains("--uid-owner ") }) {
                if (ok("-C OUTPUT $legacyOwner") && !ok("-D OUTPUT $legacyOwner")) return false
            }
            return drop(chain)
        }
    }
}
