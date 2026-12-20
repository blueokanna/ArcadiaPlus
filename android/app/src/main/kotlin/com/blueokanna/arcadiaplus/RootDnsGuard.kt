package com.blueokanna.arcadiaplus

/** Local OUTPUT only. The filter blocks DNS that escaped REDIRECT, including
 * established flows. Some Android kernels have ip6tables filter but no IPv6 NAT. */
internal class RootDnsGuard(
    uid: Int,
    binary: String,
    peer: Int?,
    private val run: (String) -> String?,
) {
    private val v6 = binary.removeSuffix("iptables") + "ip6tables"
    private val bypass = buildList {
        peer?.let { add("-m owner --uid-owner $it -j RETURN") }
        add("-o tun+ -j RETURN")
        add("-o tailscale+ -j RETURN")
        add("-o wg+ -j RETURN")
    }
    private val block = bypass + listOf(
        "-m owner --uid-owner $uid -p tcp --dport 853 -j RETURN",
        "-m owner --uid-owner $uid -p udp --dport 853 -j RETURN",
        "-p tcp --dport 53 -j REJECT", "-p udp --dport 53 -j REJECT",
        "-p tcp --dport 853 -j REJECT", "-p udp --dport 853 -j REJECT",
    )
    private val filter4 = Chain(binary, "filter", "AP_DNS_$uid")
    private val filter6 = Chain(v6, "filter", "AP_DNS_$uid")
    private val redirect = Chain(binary, "nat", "AP_DNS_$uid")
    // An OUTPUT redirect keeps the source address chosen for the original
    // destination. The loopback-only resolver accepts loopback clients only.
    private val localSource = Chain(binary, "nat", "AP_DNS_SRC_$uid", "POSTROUTING")

    private inner class Chain(command: String, table: String, val name: String, val hook: String = "OUTPUT") {
        private val prefix = "$command -t $table"
        private fun ok(args: String) = run("$prefix $args") != null
        private fun listing() = run("$prefix -S")?.lines()?.takeIf { list -> list.any { it.startsWith("-P OUTPUT ") } }
        fun available() = listing() != null
        fun attach(rules: List<String>) = ok("-N $name") && rules.all { ok("-A $name $it") } &&
            ok("-I $hook 1 -j $name") && matches(rules)
        fun matches(rules: List<String>) = ok("-C $hook -j $name") && rules.all { ok("-C $name $it") }
        fun remove(): Boolean {
            val lines = listing() ?: return false
            if ("-N $name" !in lines) return true
            val jumps = lines.count { it == "-A $hook -j $name" }
            if (jumps > 64) return false
            repeat(jumps) { if (!ok("-D $hook -j $name")) return false }
            return ok("-F $name") && ok("-X $name")
        }
    }

    private fun forwarding(port: Int) = bypass + listOf(
        "-p udp --dport 53 -j REDIRECT --to-ports $port",
        "-p tcp --dport 53 -j REDIRECT --to-ports $port",
    )
    private fun sources(port: Int) = listOf("udp", "tcp").map {
        "-o lo -d 127.0.0.1 -p $it --dport $port -m conntrack --ctstate DNAT --ctorigdstport 53 -j SNAT --to-source 127.0.0.1"
    }

    fun available() = filter4.available() && filter6.available() && redirect.available()
    fun install(port: Int) = port in 1024..65535 && filter6.attach(block) && filter4.attach(block) &&
        localSource.attach(sources(port)) && redirect.attach(forwarding(port))
    fun matches(port: Int) = redirect.matches(forwarding(port)) && localSource.matches(sources(port)) &&
        filter4.matches(block) && filter6.matches(block)
    fun remove() = redirect.remove() && localSource.remove() && filter4.remove() && filter6.remove()
}
