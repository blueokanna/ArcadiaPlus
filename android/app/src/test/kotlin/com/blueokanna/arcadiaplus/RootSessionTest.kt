package com.blueokanna.arcadiaplus

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RootSessionTest {
    private val commands = mutableListOf<String>()
    private val chains = mutableMapOf("OUTPUT" to mutableListOf<String>())
    private val filter4 = mutableMapOf("OUTPUT" to mutableListOf<String>())
    private val filter6 = mutableMapOf("OUTPUT" to mutableListOf<String>())
    private var dnsLive = false
    private var pinned = false
    private var authorized = true
    private var reject: (String) -> Boolean = { false }
    private var starts = 0
    private var stops = 0
    private var canStop = true
    private var canStartForeground = true
    private var foreground = false
    private var port = 12345
    private var writable = true
    private var saved: String? = null
    private val session = newSession()

    private fun newSession(classifier: String? = null) = RootSession(
        uid = 10123,
        findSu = { "su" },
        binaries = { listOf("iptables") },
        execute = { _, command -> when {
            command.startsWith("iptables -t filter ") -> execute(command.removePrefix("iptables -t filter "), filter4)
            command.startsWith("ip6tables -t filter ") -> execute(command.removePrefix("ip6tables -t filter "), filter6)
            command == "loader load 10123" -> "".also { pinned = true }
            command == "loader remove 10123" -> "".also { pinned = false }
            else -> execute(command.removePrefix("iptables -t nat "))
        } },
        acquireForeground = { canStartForeground.also { foreground = it } },
        releaseForeground = { foreground = false },
        startListener = { check(foreground); starts++; port },
        stopListener = { check(foreground); stops++; canStop },
        savePendingBinary = { if (writable) saved = it; writable },
        pendingBinary = saved,
        classifier = classifier,
        peerUid = { 10124 },
        startDns = { dnsLive = true; 12456 },
        stopDns = { dnsLive = false; true },
    )

    private fun execute(command: String, chains: MutableMap<String, MutableList<String>> = this.chains): String? {
        commands.add(command)
        if (command == "id -u") return if (authorized) "0\n" else "10123\n"
        if (!authorized || reject(command)) return null
        if (command == "-S") return buildString {
            appendLine("-P OUTPUT ACCEPT")
            for ((name, rules) in chains) {
                if (name != "OUTPUT") appendLine("-N $name")
                rules.forEach { appendLine("-A $name $it") }
            }
        }
        val parts = command.split(' ', limit = 3)
        val name = parts[1]
        val rule = parts.getOrNull(2).orEmpty()
        val rules = chains[name]
        val ok = when (parts[0]) {
            "-N" -> chains.putIfAbsent(name, mutableListOf()) == null
            "-S" -> rules != null
            "-F" -> rules?.clear() != null
            "-X" -> rules?.isEmpty() == true && chains.remove(name) != null
            "-A" -> rules?.add(rule) == true
            "-I" -> rules?.add(0, rule.removePrefix("1 ")) != null
            "-C" -> rules?.contains(rule) == true
            "-D" -> rules?.remove(rule) == true
            else -> error(command)
        }
        return if (ok) "" else null
    }

    @Test fun strictRootProtectsBothFamiliesAndPreservesPeerTraffic() {
        chains["POSTROUTING"] = mutableListOf()
        val root = newSession("loader")
        assertEquals(true, root.probe()["ebpf"])
        assertFalse(pinned)
        assertEquals(true, root.start(true)["protectDns"])
        assertTrue(pinned && dnsLive)
        assertEquals("iptables:bpf:dns", saved)
        val proxy = chains.getValue("ARCPLUS_10123")
        assertTrue(proxy.last().contains("-m bpf --object-pinned /sys/fs/bpf/arcadiaplus_10123"))
        assertTrue(proxy.contains("-d 100.64.0.0/10 -j RETURN"))
        for (rules in listOf(proxy, chains.getValue("AP_DNS_10123"), filter4.getValue("AP_DNS_10123"), filter6.getValue("AP_DNS_10123"))) {
            assertTrue(rules.contains("-m owner --uid-owner 10124 -j RETURN"))
            assertTrue(rules.contains("-o tun+ -j RETURN"))
            assertTrue(rules.contains("-o tailscale+ -j RETURN"))
        }
        for (table in listOf(filter4, filter6)) {
            for (protocol in listOf("udp", "tcp")) {
                for (port in listOf(53, 853)) assertTrue(table.getValue("AP_DNS_10123").contains("-p $protocol --dport $port -j REJECT"))
            }
        }
        assertEquals(true, root.probe()["active"])
        reject = { it.startsWith("-D OUTPUT -j AP_DNS") }
        assertEquals(true, root.stop()["cleanupPending"])
        assertTrue(dnsLive)
        reject = { false }
        assertEquals(false, root.stop()["cleanupPending"])
        assertFalse(dnsLive || pinned || foreground)
        assertEquals(setOf("OUTPUT", "POSTROUTING"), chains.keys)
        assertEquals(setOf("OUTPUT"), filter6.keys)
        assertEquals(setOf("OUTPUT"), filter4.keys)
    }

    @Test fun failedIpv6FilterRollsBackWithoutPermittingPlaintext() {
        chains["POSTROUTING"] = mutableListOf()
        reject = { it.contains("--dport 853 -j REJECT") }
        assertEquals(false, session.start(true)["active"])
        assertFalse(session.hasResources() || foreground || dnsLive)
        assertEquals(setOf("OUTPUT"), filter6.keys)
        assertTrue(chains.getValue("OUTPUT").isEmpty())
    }

    @Test fun classifierUnavailableAfterProbeFallsBackBeforeAttaching() {
        chains["POSTROUTING"] = mutableListOf()
        val root = newSession("loader")
        assertEquals(true, root.probe()["ebpf"])
        reject = { it.contains("-m bpf") }
        val state = root.start(true)
        assertEquals(true, state["active"])
        assertEquals(true, state["protectDns"])
        assertEquals(false, state["ebpf"])
        assertFalse(pinned)
        assertEquals("iptables:dns", saved)
        val rules = chains.getValue("ARCPLUS_10123")
        assertEquals(1, rules.count { it.contains("REDIRECT") })
        for (network in listOf("10.0.0.0/8", "100.64.0.0/10", "172.16.0.0/12", "192.168.0.0/16")) {
            assertTrue(rules.dropLast(1).contains("-d $network -j RETURN"))
        }
        assertEquals(false, root.stop()["cleanupPending"])
    }

    @Test fun coldStartChecksClassifierAndAuthorizationBeforeBinding() {
        val root = newSession("loader")
        authorized = false
        assertEquals(false, root.start()["active"])
        assertEquals(0, starts)
        authorized = true
        assertEquals(true, root.start()["ebpf"])
        assertTrue(pinned)
        assertEquals(false, root.stop()["cleanupPending"])
        assertFalse(pinned)
    }

    @Test fun interruptedRootCaptureRemovesOnlyTheJournaledResources() {
        chains["POSTROUTING"] = mutableListOf("-j other")
        val root = newSession("loader")
        root.probe()
        assertEquals(true, root.start(true)["active"])
        val replacement = newSession("loader")
        assertEquals(true, replacement.status()["cleanupPending"])
        assertEquals(false, replacement.stop()["cleanupPending"])
        assertFalse(pinned)
        assertEquals(listOf("-j other"), chains["POSTROUTING"])
        assertTrue(filter4.getValue("OUTPUT").isEmpty())
        assertTrue(filter6.getValue("OUTPUT").isEmpty())
    }

    @Test fun probeNeverAttachesRulesOrStartsTheListener() {
        authorized = false
        assertEquals(false, session.probe()["ready"])
        assertEquals(listOf("id -u"), commands)
        authorized = true
        assertEquals(true, session.probe()["ready"])
        reject = { it.contains("-j REDIRECT") }
        assertEquals(false, session.probe()["ready"])
        assertFalse(commands.any { it.contains(" OUTPUT ") })
        assertEquals(setOf("OUTPUT"), chains.keys)
        assertEquals(0, starts)
    }

    @Test fun missingConnectionTrackingDoesNotExposeTheSwitch() {
        reject = { it.contains("-m conntrack") }
        assertEquals(false, session.probe()["ready"])
        assertEquals(setOf("OUTPUT"), chains.keys)
        assertTrue(chains.getValue("OUTPUT").isEmpty())
        assertTrue(session.canStartVpn())
    }

    @Test fun foregroundDenialLeavesTheNetworkUntouched() {
        canStartForeground = false
        assertEquals(false, session.start()["active"])
        assertEquals(0, starts)
        assertEquals(listOf("id -u", "-S"), commands)
        assertTrue(session.canStartVpn())
        assertTrue(newSession().canStartVpn())
    }

    @Test fun listenerFailureReleasesForegroundBeforeVpnFallback() {
        port = -1
        assertEquals(false, session.start()["active"])
        assertFalse(foreground)
        assertEquals(0, stops)
        assertTrue(session.canStartVpn())
        assertEquals(setOf("OUTPUT"), chains.keys)
    }

    @Test fun repeatedChecksAndStartsDoNotTouchLiveRules() {
        chains.getValue("OUTPUT").add("-j unrelated")
        assertEquals(true, session.start()["active"])
        val snapshot = chains.mapValues { it.value.toList() }
        commands.clear()
        assertEquals(true, session.probe()["active"])
        assertEquals(true, session.start()["active"])
        assertTrue(commands.all { it == "id -u" || it.startsWith("-C ") })
        assertEquals(snapshot, chains)
        assertEquals(1, starts)
        assertEquals(false, session.stop()["active"])
        session.stop()
        assertEquals(listOf("-j unrelated"), chains["OUTPUT"])
        assertEquals(1, stops)
    }

    @Test fun revokedAccessAndFailedDetachKeepListenerUntilRetry() {
        session.start()
        authorized = false
        assertEquals(false, session.probe()["ready"])
        assertEquals(true, session.stop()["cleanupPending"])
        assertEquals(session.status(), session.stop())
        assertEquals(0, stops)
        assertTrue(foreground)
        authorized = true
        assertEquals(false, session.stop()["cleanupPending"])
        assertFalse(foreground)
        assertFalse(session.hasResources())
        assertEquals(1, stops)
        assertTrue(chains.getValue("OUTPUT").isEmpty())
    }

    @Test fun failedVerificationWithFailedRollbackIsNotReportedAsActive() {
        reject = { it.startsWith("-C OUTPUT") || it.startsWith("-D OUTPUT") }
        val result = session.start()
        assertEquals(false, result["active"])
        assertEquals(true, result["cleanupPending"])
        assertEquals(0, stops)
        reject = { false }
        canStop = false
        assertEquals(true, session.stop()["cleanupPending"])
        assertTrue(chains.getValue("OUTPUT").isEmpty())
        canStop = true
        assertEquals(false, session.stop()["cleanupPending"])
        assertEquals(2, stops)
    }

    @Test fun newSessionReconcilesDuplicateOrphanJumpsWithoutStartingListener() {
        session.start()
        val output = chains.getValue("OUTPUT")
        output.add(output.single())
        saved = null // Simulate an upgrade from a build without the cleanup marker.
        assertEquals(true, newSession().probe()["ready"])
        assertTrue(output.isEmpty())
        assertEquals(setOf("OUTPUT"), chains.keys)
        assertEquals(1, starts)
        assertEquals(0, stops)
    }

    @Test fun processRestartRequiresExplicitCleanupWithoutRestartingCapture() {
        session.start()
        val next = newSession()
        commands.clear()
        assertEquals(true, next.status()["cleanupPending"])
        assertEquals(false, next.probe()["ready"])
        assertEquals(false, next.start()["active"])
        assertTrue(commands.isEmpty())
        assertFalse(next.canStartVpn())
        authorized = false
        assertEquals(true, next.stop()["cleanupPending"])
        assertEquals(listOf("id -u"), commands)
        authorized = true
        assertEquals(false, next.stop()["cleanupPending"])
        assertTrue(newSession().canStartVpn())
        assertTrue(chains.getValue("OUTPUT").isEmpty())
        assertEquals(1, starts)
        assertEquals(0, stops)
    }

    @Test fun untrustedOrUnavailableSavedBinaryCannotBeExecuted() {
        saved = "/unexpected/iptables"
        val next = newSession()
        assertEquals(true, next.stop()["cleanupPending"])
        assertTrue(commands.isEmpty())
    }

    @Test fun failedJournalWritePreventsListenerAndFirewallChanges() {
        writable = false
        assertEquals(false, session.start()["active"])
        assertEquals(0, starts)
        assertEquals(listOf("id -u", "-S"), commands)
        assertTrue(session.canStartVpn())
    }

    @Test fun vpnTeardownCannotStopTheProxyDuringCaptureOrFailedCleanup() {
        var shutdowns = 0
        session.start()
        session.stopProxyIfIdle { shutdowns++ }
        reject = { it.startsWith("-D OUTPUT") }
        assertEquals(true, session.stop()["cleanupPending"])
        session.stopProxyIfIdle { shutdowns++ }
        reject = { false }
        commands.clear()
        assertEquals(true, session.probe()["cleanupPending"])
        assertTrue(commands.isEmpty())
        assertEquals(0, shutdowns)
        assertEquals(0, stops)
        session.stop()
        session.stopProxyIfIdle { shutdowns++ }
        assertEquals(1, shutdowns)
        assertEquals(1, stops)
    }
}
