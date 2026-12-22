package com.blueokanna.arcadiaplus

/** Serializes listener ownership and firewall changes across Android worker threads. */
internal class RootSession(
    private val uid: Int,
    private val findSu: () -> String?,
    private val binaries: () -> List<String>,
    private val execute: (String, String) -> String?,
    private val acquireForeground: () -> Boolean,
    private val releaseForeground: () -> Unit,
    private val startListener: () -> Int,
    private val stopListener: () -> Boolean,
    private val savePendingBinary: (String?) -> Boolean,
    pendingBinary: String? = null,
    private val classifier: String? = null,
    private val peerUid: () -> Int? = { null },
    private val startDns: () -> Int = { -1 },
    private val stopDns: () -> Boolean = { false },
    private val openLease: ((String, String) -> RootCommandLease?)? = null,
) {
    init { require(uid > 0) }

    private val chain = "ARCPLUS_$uid"
    private val testChain = "ARCPLUS_TEST_$uid"
    private val owner = "-m owner --uid-owner $uid -j RETURN"
    private val local = "-o lo -j RETURN"
    private val newTcp = "-p tcp -m conntrack --ctstate NEW"
    private val jump = "$newTcp -j $chain"
    private val legacyOwner = "-m owner --uid-owner $uid $newTcp -j RETURN"
    private var resources: Firewall? = null
    private var lease: RootCommandLease? = null
    @Volatile private var pendingBinary = pendingBinary
    private var port: Int? = null
    private var dnsPort: Int? = null
    private var guard: RootDnsGuard? = null
    private var foreground = false
    private var installed = false
    private var ready = false
    private var ebpf = false
    private val pin = "/sys/fs/bpf/arcadiaplus_$uid"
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
        put("ebpf", ready && ebpf)
        put("protectDns", installed && ready && guard != null)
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
    fun start(protectDns: Boolean = false) = prepare(activate = true, protectDns = protectDns)

    private fun prepare(activate: Boolean, protectDns: Boolean = false): Map<String, Any> {
        val current = resources
        if (current != null && installed) {
            val verified = current.authorized() && current.matches(checkNotNull(port)) &&
                (!activate || (guard != null) == protectDns) && guard?.matches(dnsPort ?: -1) != false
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
            if (!activate || (classifier != null && !ready)) {
                when (firewall.probe()) {
                    true -> if (!activate) return report(true)
                    false -> continue
                    null -> return report(false, "Cannot remove the probe chain")
                }
            }
            // Commit before changing the firewall. A killed process cannot run finally blocks.
            val dns = if (protectDns) firewall.dnsGuard() else null
            if (dns?.available() == false) continue
            val journal = binary + (if (ebpf) ":bpf" else "") + (if (protectDns) ":dns" else "")
            if (!savePendingBinary(journal)) return report(false, "Cannot record root cleanup state")
            pendingBinary = journal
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
            lease = openLease?.invoke(su, journal)
            if (openLease != null && lease == null) {
                if (!release()) return status()
                return report(false, "Cannot open the root firewall connection")
            }
            val live = Firewall(su, binary, connection = lease)
            resources = live
            if (dns != null) {
                val listener = startDns()
                if (listener !in 1024..65535) {
                    if (!release()) return status()
                    return report(false, "Cannot start the encrypted DNS listener")
                }
                dnsPort = listener
                guard = live.dnsGuard()
            }
            if (guard?.install(dnsPort ?: -1) != false && live.install(bound)) {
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
        if ((resources == null && port == null && guard == null) || lease?.connected == false) {
            val su = findSu() ?: return report(false, "su executable not found")
            val transport = saved.removeSuffix(":dns")
            val binary = binaries().firstOrNull { it == transport.removeSuffix(":bpf") }
                ?: return report(false, "The original iptables executable is unavailable")
            lease = openLease?.invoke(su, saved)
            if (openLease != null && lease == null) return report(false, "Cannot open the root firewall connection")
            val firewall = Firewall(su, binary, pinned = transport.endsWith(":bpf"), connection = lease)
            if (lease == null && !firewall.authorized()) return report(false, "su did not provide UID 0")
            resources = firewall
            if (saved.endsWith(":dns")) guard = firewall.dnsGuard()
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
        if (guard?.remove() == false) {
            report(false, "DNS firewall cleanup failed")
            return false
        }
        guard = null
        lease?.disarm()
        lease = null
        if (dnsPort != null && !stopDns()) {
            report(false, "DNS listener did not stop")
            return false
        }
        dnsPort = null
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

    private inner class Firewall(
        val su: String, val binary: String, private var pinned: Boolean = false,
        private val connection: RootCommandLease? = null,
    ) {
        private val peer = peerUid()?.takeIf { it > 0 && it != uid }
        private fun command(value: String) = if (connection == null) execute(su, value) else connection.execute(value)
        fun dnsGuard() = RootDnsGuard(uid, binary, peer, ::command)
        private val exemptions = buildList {
            add(owner)
            add(local)
            peer?.let { add("-m owner --uid-owner $it -j RETURN") }
            add("-o tun+ -j RETURN")
            add("-o tailscale+ -j RETURN")
            add("-o wg+ -j RETURN")
            add("-d 100.64.0.0/10 -j RETURN")
            add("-p tcp --dport 53 -j RETURN")
            add("-p tcp --dport 853 -j RETURN")
        }
        private val privateRanges = listOf("0.0.0.0/8", "10.0.0.0/8", "127.0.0.0/8", "169.254.0.0/16",
            "172.16.0.0/12", "192.168.0.0/16", "224.0.0.0/3").map { "-d $it -j RETURN" }
        fun authorized() = execute(su, "id -u")?.trim() == "0"
        private fun run(args: String) = command("$binary -t nat $args")
        private fun ok(args: String) = run(args) != null
        fun list() = run("-S")?.takeIf { table -> table.lineSequence().any { it.startsWith("-P OUTPUT ") } }
        fun exists(table: String, name: String) = table.lineSequence().any { it == "-N $name" }
        fun drop(name: String) = ok("-F $name") && ok("-X $name")

        private fun redirect(port: Int): String {
            val match = if (pinned) " -m bpf --object-pinned $pin" else ""
            return "-p tcp$match -j REDIRECT --to-ports $port"
        }

        private fun loadClassifier(): Boolean {
            val path = classifier ?: return false
            if (command("$path remove $uid") == null) return false
            pinned = command("$path load $uid") != null
            return pinned
        }

        private fun detachClassifier(): Boolean {
            if (!pinned) return true
            val path = classifier ?: return false
            if (command("$path remove $uid") == null) return false
            pinned = false
            return true
        }

        private fun rules(port: Int) = exemptions + (if (pinned) emptyList() else privateRanges) + redirect(port)
        private fun populate(name: String, port: Int) = rules(port).all { ok("-A $name $it") }

        fun probe(): Boolean? {
            // The test chain must never be reachable from OUTPUT, even briefly.
            if (!ok("-N $testChain")) return false
            ebpf = false
            fun verify() = ok("-A $testChain $newTcp -j RETURN") && populate(testChain, 1) &&
                ok("-C $testChain $newTcp -j RETURN") && ok("-C $testChain ${redirect(1)}")
            if (loadClassifier()) {
                ebpf = verify()
                if (!detachClassifier() || (!ebpf && !ok("-F $testChain"))) {
                    drop(testChain)
                    return null
                }
            }
            val verified = ebpf || verify()
            return if (drop(testChain)) verified else null
        }

        fun install(port: Int): Boolean {
            if (!ok("-N $chain")) return false
            // A kernel can lose BPF support after the foreground probe. Build
            // and verify the replacement only while the chain is detached.
            if (ebpf && !(loadClassifier() && populate(chain, port) && ok("-C $chain ${redirect(port)}"))) {
                if (!ok("-F $chain") || !detachClassifier()) return false
                ebpf = false
                val journal = checkNotNull(pendingBinary).replace(":bpf", "")
                if (!savePendingBinary(journal)) return false
                pendingBinary = journal
            }
            if (!ebpf && !populate(chain, port)) return false
            return ok("-I OUTPUT 1 $jump") && matches(port)
        }

        fun matches(port: Int) = ok("-C OUTPUT $jump") && rules(port).all { ok("-C $chain $it") }

        fun cleanup(): Boolean {
            val table = list() ?: return false
            if (!exists(table, chain)) return detachClassifier()
            val jumps = table.lineSequence().count { it.startsWith("-A OUTPUT ") && it.endsWith(" -j $chain") }
            if (jumps > 64) return false
            repeat(jumps) { if (!ok("-D OUTPUT $jump")) return false }
            // Older builds placed the owner exemption directly before the jump.
            if (jumps > 0 && !table.lineSequence().any { it.startsWith("-A $chain ") && it.contains("--uid-owner ") }) {
                if (ok("-C OUTPUT $legacyOwner") && !ok("-D OUTPUT $legacyOwner")) return false
            }
            if (!drop(chain)) return false
            if (table.lineSequence().any { it.startsWith("-A $chain ") && it.contains(pin) }) pinned = true
            return detachClassifier()
        }
    }
}
