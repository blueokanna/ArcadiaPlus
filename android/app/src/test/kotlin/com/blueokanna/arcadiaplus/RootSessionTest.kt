package com.blueokanna.arcadiaplus

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RootSessionTest {
    private val commands = mutableListOf<String>()
    private val chains = mutableMapOf("OUTPUT" to mutableListOf<String>())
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

    private fun newSession() = RootSession(
        uid = 10123,
        findSu = { "su" },
        binaries = { listOf("iptables") },
        execute = { _, command -> execute(command.removePrefix("iptables -t nat ")) },
        acquireForeground = { canStartForeground.also { foreground = it } },
        releaseForeground = { foreground = false },
        startListener = { check(foreground); starts++; port },
        stopListener = { check(foreground); stops++; canStop },
        savePendingBinary = { if (writable) saved = it; writable },
        pendingBinary = saved,
    )

    private fun execute(command: String): String? {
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
