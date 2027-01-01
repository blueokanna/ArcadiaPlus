package com.blueokanna.arcadiaplus

import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PhysicalRouteTest {
    private val wifi = setOf(1)
    private val cell = setOf(0)
    private val types = mapOf(10 to wifi, 11 to wifi, 12 to cell)

    @Test fun anUnrelatedValidatedLinkCannotBecomeTheResolver() {
        assertEquals(10, physicalUnderlay(wifi, setOf(10, 12), types - 11, setOf(12)))
        assertNull(physicalUnderlay(wifi, setOf(12), types, setOf(12)))
        assertNull(physicalUnderlay(wifi, emptySet(), types, setOf(12)))
    }

    @Test fun handoverRequiresOneMatchingLinkOrOneValidatedCandidate() {
        assertNull(physicalUnderlay(wifi, types.keys, types, emptySet()))
        assertNull(physicalUnderlay(wifi, types.keys, types, setOf(10, 11)))
        assertEquals(11, physicalUnderlay(wifi, types.keys, types, setOf(11, 12)))
        assertEquals(12, physicalUnderlay(cell, types.keys, types, setOf(10, 12)))
    }

    @Test fun incompleteOrHiddenCapabilitiesDoNotGuessBetweenNetworks() {
        assertNull(physicalUnderlay(emptySet(), types.keys, types, setOf(10)))
        assertNull(physicalUnderlay(wifi, setOf(10, 13), types, setOf(10)))
        assertNull(physicalUnderlay(wifi, setOf(10), types, setOf(10)))
        assertNull(physicalUnderlay(emptySet(), setOf(10), types, emptySet()))
        assertEquals(10, physicalUnderlay(emptySet(), setOf(10), mapOf(10 to wifi), emptySet()))
    }

    private val link = PhysicalRoute(10L, "wlan0", setOf("10.0.0.9/24"), listOf("10.0.0.53"), setOf("10.0.0.1"))

    @Test fun availableOnlyCanRecoverWithoutAnotherSystemCallback() {
        val links = PhysicalLinks<Int>()
        links.available(10)
        links.readMissing({ null }, { null })
        assertEquals(true, links.hasCandidates)
        assertNull(links.select(10, null))
        links.readMissing({ wifi to true }, { null })
        assertNull(links.select(99, wifi))
        links.readMissing({ error("capabilities already received") }, { link })
        assertEquals(10, links.select(99, wifi))
        assertEquals(10, links.select(10, null))
        links.lost(10)
        links.readMissing({ error("lost network") }, { error("lost network") })
        assertEquals(false, links.hasCandidates)
        assertNull(links.select(99, wifi))
    }

    @Test fun pendingReplacementCannotLeakQueriesToAnOldLink() {
        val links = PhysicalLinks<Int>()
        links.link(10, link)
        links.capabilities(10, wifi, true)
        links.available(11)
        assertNull(links.select(99, wifi))
        links.capabilities(11, wifi, false)
        assertNull(links.select(99, wifi))
        links.lost(11)
        assertEquals(10, links.select(99, wifi))
        links.capabilities(10, cell, true)
        assertNull(links.select(99, wifi))
    }

    @Test fun startupAndFirstCallbackPublishTheSameRouteOnlyOnce() {
        val routes = PhysicalRoutePublisher()
        val token = Any()
        val sent = mutableListOf<String>()
        routes.attach(token)
        routes.update(token, link, true) { sent.add(it) }
        routes.update(token, link, false) { sent.add(it) }
        routes.update(token, link.copy(handle = 11L), false) { sent.add(it) }
        routes.update(token, null, false) { sent.add(it) }
        routes.update(token, null, false) { sent.add(it) }
        routes.update(token, link, false) { sent.add(it) }
        assertEquals(listOf("10.0.0.53", "10.0.0.53", "", "10.0.0.53"), sent)
    }

    @Test fun lateStartupAndCallbacksCannotRestoreDnsAfterStopOrReplacement() {
        val routes = PhysicalRoutePublisher()
        val old = Any()
        val current = Any()
        val sent = mutableListOf<String>()
        routes.attach(old)
        routes.update(old, null, false) { sent.add(it) }
        routes.update(old, link, true) { sent.add(it) }
        routes.attach(current)
        routes.update(current, link, true) { sent.add(it) }
        routes.detach(old) { sent.add(it) }
        routes.update(old, null, false) { sent.add(it) }
        routes.detach(current) { sent.add(it) }
        routes.update(current, link, false) { sent.add(it) }
        routes.detach(current) { sent.add(it) }
        assertEquals(listOf("", "10.0.0.53", ""), sent)
    }

    @Test fun failedDeliveryIsRetriedAndLateStartupCannotUndoIt() {
        val routes = PhysicalRoutePublisher()
        val token = Any()
        routes.attach(token)
        assertEquals(true, routes.update(token, link, false) { true })
        assertEquals(false, routes.update(token, null, false) { false })
        routes.update(token, link, true) { error("late startup") }
        val sent = mutableListOf<String>()
        routes.update(token, link, false) { sent.add(it) }
        routes.update(token, link, false) { sent.add(it) }
        assertEquals(listOf("10.0.0.53"), sent)
    }

    @Test fun destructionBeforeAnyCallbackClearsThePreviousResolver() {
        val routes = PhysicalRoutePublisher()
        val token = Any()
        val sent = mutableListOf<String>()
        routes.attach(token)
        routes.detach(token) { sent.add(it) }
        routes.update(token, link, true) { sent.add(it) }
        assertEquals(listOf(""), sent)
    }

    @Test fun idleDnsFollowsTheDefaultRouteAndYieldsToVpnOwnership() {
        val routes = PhysicalRoutePublisher()
        val token = Any()
        val sent = mutableListOf<String>()
        routes.updateWhileIdle({ 10L to "10.0.0.53" }, sent::add)
        routes.updateWhileIdle({ 10L to "10.0.0.53" }, sent::add)
        routes.updateWhileIdle({ 11L to "10.0.0.53" }, sent::add)
        routes.attach(token)
        routes.updateWhileIdle({ error("VPN owns DNS") }, sent::add)
        routes.update(token, link, true, sent::add)
        routes.detach(token) { sent.add(it) }
        routes.updateWhileIdle({ 11L to "10.0.0.53" }, sent::add)
        assertEquals(listOf("10.0.0.53", "10.0.0.53", "10.0.0.53", "", "10.0.0.53"), sent)
    }

    @Test fun attachmentDoesNotWaitForNativeWritesOrInheritAnOldResult() {
        val routes = PhysicalRoutePublisher()
        val old = Any()
        val next = Any()
        val writing = CountDownLatch(1)
        val resume = CountDownLatch(1)
        val workers = Executors.newFixedThreadPool(2)
        val sent = mutableListOf<String>()
        routes.attach(old)
        try {
            val first = workers.submit {
                routes.update(old, link, false) {
                    writing.countDown()
                    check(resume.await(5, TimeUnit.SECONDS))
                    sent.add(it)
                }
            }
            check(writing.await(5, TimeUnit.SECONDS))
            workers.submit { routes.attach(next) }.get(2, TimeUnit.SECONDS)
            resume.countDown()
            first.get(5, TimeUnit.SECONDS)
            routes.detach(old) { error("retired service") }
            routes.update(next, link, true) { sent.add(it) }
            assertEquals(listOf("10.0.0.53", "10.0.0.53"), sent)
        } finally {
            resume.countDown()
            workers.shutdownNow()
        }
    }
}
