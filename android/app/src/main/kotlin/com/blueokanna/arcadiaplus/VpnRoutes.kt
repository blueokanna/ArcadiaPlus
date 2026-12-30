package com.blueokanna.arcadiaplus

import java.math.BigInteger
import java.net.Inet6Address
import java.net.InetAddress

internal object VpnRoutes {
    // VPN unicast policy must never take ownership of LAN discovery groups.
    val discoveryPrefixes = listOf(
        "224.0.0.0" to 4,
        "255.255.255.255" to 32,
        "ff00::" to 8,
    ).map { (host, prefix) -> InetAddress.getByName(host) to prefix }

    val lanPrefixes = listOf(
        "10.0.0.0" to 8,
        "169.254.0.0" to 16,
        "172.16.0.0" to 12,
        "192.168.0.0" to 16,
        "fc00::" to 7,
        "fe80::" to 10,
    ).map { (host, prefix) -> InetAddress.getByName(host) to prefix } + discoveryPrefixes

    fun exclusions(captureLan: Boolean, protectDns: Boolean) =
        if (captureLan || protectDns) discoveryPrefixes else lanPrefixes

    /** Android 7–12 can express the same policy using included CIDRs. */
    fun withoutLan(exclusions: List<Pair<InetAddress, Int>> = lanPrefixes): List<Pair<InetAddress, Int>> = buildList {
        for (bytes in listOf(4, 16)) {
            val bits = bytes * 8
            val end = BigInteger.ONE.shiftLeft(bits)
            val excluded = exclusions.mapNotNull { (address, prefix) ->
                if (address.address.size == bytes) BigInteger(1, address.address) to prefix else null
            }.sortedBy { it.first }

            var first = BigInteger.ZERO
            for ((start, prefix) in excluded + (end to bits)) {
                while (first < start) {
                    val alignment = if (first.signum() == 0) bits else first.lowestSetBit
                    val span = minOf(alignment, (start - first).bitLength() - 1)
                    val encoded = first.toByteArray()
                    val address = ByteArray(bytes)
                    val count = minOf(bytes, encoded.size)
                    encoded.copyInto(address, bytes - count, encoded.size - count)
                    val host = if (bytes == 16) Inet6Address.getByAddress(null, address, -1)
                        else InetAddress.getByAddress(address)
                    add(host to (bits - span))
                    first += BigInteger.ONE.shiftLeft(span)
                }
                first = start + BigInteger.ONE.shiftLeft(bits - prefix)
            }
        }
    }
}
