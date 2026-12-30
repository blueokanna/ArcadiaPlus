package com.blueokanna.arcadiaplus

import java.math.BigInteger
import java.net.InetAddress
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VpnRoutesTest {
    @Test
    fun legacyRouteSetCapturesExactlyTheComplementInBothFamilies() {
        for (capture in listOf(false, true)) for (strict in listOf(false, true)) {
            verify(VpnRoutes.exclusions(capture, strict), capture || strict)
        }
    }

    private fun verify(exclusions: List<Pair<InetAddress, Int>>, capture: Boolean) {
        val routes = VpnRoutes.withoutLan(exclusions)
        for (bytes in listOf(4, 16)) {
            fun ranges(prefixes: List<Pair<InetAddress, Int>>) = prefixes
                .filter { it.first.address.size == bytes }
                .map { (address, prefix) ->
                    val start = BigInteger(1, address.address)
                    start to (start + BigInteger.ONE.shiftLeft(bytes * 8 - prefix))
                }

            val partition = (ranges(routes) + ranges(exclusions)).sortedBy { it.first }
            var boundary = BigInteger.ZERO
            for ((start, end) in partition) {
                assertEquals(boundary, start)
                assertTrue(end > start)
                boundary = end
            }
            assertEquals(BigInteger.ONE.shiftLeft(bytes * 8), boundary)
        }

        fun captured(host: String): Boolean {
            val address = InetAddress.getByName(host).address
            val value = BigInteger(1, address)
            return routes.any { (network, prefix) ->
                val raw = network.address
                val shift = address.size * 8 - prefix
                address.size == raw.size &&
                    value.shiftRight(shift) == BigInteger(1, raw).shiftRight(shift)
            }
        }

        assertTrue(captured("198.18.0.2"))
        assertTrue(captured("2606:4700::1111"))
        for (ip in listOf("224.0.0.167", "224.0.0.251", "239.255.255.250", "255.255.255.255", "ff02::fb")) {
            assertFalse(captured(ip))
        }
        for (ip in listOf("10.0.0.1", "169.254.255.255", "192.168.1.1", "fd00::1234", "fe80::1", "fd7a:115c:a1e0::2")) {
            assertEquals(capture, captured(ip))
        }
    }
}
