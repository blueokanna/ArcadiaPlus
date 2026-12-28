package com.blueokanna.arcadiaplus

import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VpnBridgeTest {
    private val bridge = VpnBridge()
    private val first = Any()
    private val next = Any()

    @Test fun aRecycledFdDoesNotConfirmAnEarlierFlutterRequest() {
        val old = VpnStart(42)
        val current = VpnStart(42)
        assertFalse(current.matches(42, old.session))
        assertFalse(current.matches(43, current.session))
        assertFalse(current.matches(42, -1L))
        assertTrue(current.matches(42, current.session))
        assertTrue(current.session > old.session)
    }

    @Test fun fullStopRetainsEachFailedStageAndClosesTheDescriptorOnce() {
        var joins = 0
        var closes = 0
        var stops = 0
        assertTrue(bridge.open(first, { true }, { true }, {
            check(++joins > 1)
            closes++
        }))
        assertTrue(runCatching { bridge.close(first) { check(++stops > 1) } }.isFailure)
        assertEquals(0, stops)
        assertTrue(bridge.cleanupPending)
        assertFalse(bridge.retryCleanup({ false }))
        assertEquals(1, joins)
        assertTrue(runCatching { bridge.retryCleanup() }.isFailure)
        assertTrue(bridge.cleanupPending)
        assertEquals(1, closes)
        assertTrue(bridge.retryCleanup())
        assertTrue(bridge.retryCleanup())
        assertFalse(bridge.cleanupPending)
        assertEquals(2, joins)
        assertEquals(1, closes)
        assertEquals(2, stops)
    }

    @Test fun replacementJoinsTheOldWorkerWithoutReplayingItsProxyShutdown() {
        var joins = 0
        assertTrue(bridge.open(first, { true }, { true }, { check(++joins > 1) }))
        assertTrue(runCatching { bridge.close(first) { error("old shutdown") } }.isFailure)
        assertTrue(bridge.open(next, { true }, { joins == 2 }, {}))
        assertTrue(bridge.ready(next))
        assertFalse(bridge.retryCleanup({ true }) { error("late stop") })
        bridge.close(next)
        assertFalse(bridge.cleanupPending)
    }

    @Test fun cancelledConsentStopsOnlyAnIdleEngineOfTheSameSession() {
        var shutdowns = 0
        assertFalse(bridge.retryCleanup({ false }) { shutdowns++ })
        assertEquals(0, shutdowns)
        assertTrue(bridge.retryCleanup({ true }) { shutdowns++ })
        assertEquals(1, shutdowns)
        assertTrue(bridge.open(next, { true }, { true }, {}))
        assertFalse(bridge.retryCleanup({ true }) { shutdowns++ })
        assertEquals(1, shutdowns)
    }

    @Test fun descriptorIsRetainedUntilWorkerExitAndRetryCannotCloseSuccessor() {
        var attempts = 0
        var closed = false
        assertTrue(bridge.open(first, { true }, { true }, {
            check(++attempts > 1)
            closed = true
        }))
        assertTrue(runCatching { bridge.close(first) }.isFailure)
        assertFalse(closed)
        assertTrue(bridge.cleanupPending)
        assertTrue(bridge.retryCleanup())
        assertTrue(closed)
        assertFalse(bridge.cleanupPending)
        assertTrue(bridge.open(next, { true }, { true }, { error("stale cleanup") }))
        assertFalse(bridge.retryCleanup())
        assertTrue(bridge.ready(next))
    }

    @Test fun lateShutdownDoesNotStopTheNewProxyOrClearItsProtection() {
        val events = mutableListOf<String>()
        assertTrue(bridge.open(first, { true }, { events.add("open") }, { events.add("clear") }))
        assertTrue(bridge.open(first, { true }, { error("double init") }, {}))
        assertTrue(bridge.open(next, { true }, { events.add("next") }, { events.add("done") }))
        assertFalse(bridge.runIfOwner(first) { error("old packet loop resumed") })
        assertFalse(bridge.open(first, { false }, { error("retired service") }, {}))
        bridge.close(first) { error("stale proxy stop") }
        assertTrue(bridge.ready(next))
        bridge.close(next) { events.add("stop proxy") }
        bridge.close(next) { error("double close") }
        assertEquals(listOf("open", "clear", "next", "done", "stop proxy"), events)
    }

    @Test fun failedOrSupersededInitializationCleansUpBeforeRetry() {
        var cleared = 0
        var current = true
        assertFalse(bridge.open(first, { true }, { false }, { cleared++ }))
        assertFalse(bridge.open(first, { current }, { current = false; true }, { cleared++ }))
        assertFalse(bridge.ready(first))
        assertFalse(bridge.ready(null))
        assertEquals(2, cleared)
        assertTrue(bridge.open(next, { true }, { true }, {}))
    }

    @Test fun incompleteCleanupIsRetriedBeforeAnyOtherInitialization() {
        var attempts = 0
        assertTrue(bridge.open(first, { true }, { true }, { check(++attempts > 1) }))
        val failure = runCatching { bridge.open(next, { true }, { error("early init") }, {}) }
        assertTrue(failure.isFailure)
        assertFalse(bridge.ready(first))
        assertFalse(bridge.ready(next))
        assertTrue(bridge.open(next, { true }, { attempts == 2 }, {}))
    }

    @Test fun replacementChecksCurrencyAgainAfterJoiningTheOldLoop() {
        var current = true
        assertTrue(bridge.open(first, { true }, { true }, { current = false }))
        assertFalse(bridge.open(next, { current }, { error("retired during join") }, {}))
        assertFalse(bridge.ready(first))
        assertFalse(bridge.ready(next))
    }

    @Test fun readersStayResponsiveWhileWorkersWaitForTheOldLoopAndProxy() {
        val workers = Executors.newFixedThreadPool(3)
        val joining = CountDownLatch(1)
        val resume = CountDownLatch(1)
        val starting = CountDownLatch(1)
        val events = mutableListOf<String>()
        try {
            assertTrue(bridge.open(first, { true }, { true }, {
                joining.countDown()
                check(resume.await(5, TimeUnit.SECONDS))
                events.add("joined")
            }))
            val stopping = workers.submit { bridge.close(first) { events.add("proxy stopped") } }
            assertTrue(joining.await(5, TimeUnit.SECONDS))
            val opening = workers.submit<Boolean> {
                starting.countDown()
                bridge.open(next, { true }, { events.add("opened") }, {})
            }
            assertTrue(starting.await(5, TimeUnit.SECONDS))
            assertTrue(workers.submit<Boolean> {
                !bridge.ready(first) && !bridge.ready(next)
            }.get(2, TimeUnit.SECONDS))
            assertFalse(opening.isDone)
            resume.countDown()
            stopping.get(5, TimeUnit.SECONDS)
            assertTrue(opening.get(5, TimeUnit.SECONDS))
            assertEquals(listOf("joined", "proxy stopped", "opened"), events)
        } finally {
            resume.countDown()
            workers.shutdownNow()
        }
    }
}
