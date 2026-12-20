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
        val routes = VpnRoutes.withoutLan()
        for (bytes in listOf(4, 16)) {
            fun ranges(prefixes: List<Pair<InetAddress, Int>>) = prefixes
                .filter { it.first.address.size == bytes }
                .map { (address, prefix) ->
                    val start = BigInteger(1, address.address)
                    start to (start + BigInteger.ONE.shiftLeft(bytes * 8 - prefix))
                }

            val partition = (ranges(routes) + ranges(VpnRoutes.lanPrefixes)).sortedBy { it.first }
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
        assertFalse(captured("10.0.0.1"))
        assertFalse(captured("169.254.255.255"))
        assertFalse(captured("fd00::1234"))
        assertFalse(captured("fe80::1"))
    }
}
