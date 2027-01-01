package com.blueokanna.arcadiaplus

import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.util.zip.DeflaterOutputStream

/** SRS v1 domain matcher. Each 1 MiB block ends at a complete row, just as in
 * the portable encoder. Record its size while normalizing so the rule count
 * can precede the compressed matchers without another pass or temporary body. */
internal class DomainRuleIndex {
    private val blocks = ArrayList<Int>()
    private var blockSize = 0
    private var blockEntries = 0
    private var maxEntries = 0

    fun add(length: Int) {
        if (blockSize + length > (1 shl 20)) {
            blocks.add(blockSize)
            blockSize = 0
            blockEntries = 0
        }
        blockSize += length
        blockEntries++
        maxEntries = maxOf(maxEntries, blockEntries)
    }

    fun encode(source: File, output: OutputStream) {
        val sizes = blocks + blockSize
        val matcher = Matcher(sizes.max(), maxEntries)
        output.write(byteArrayOf(83, 82, 83, 1))
        DeflaterOutputStream(output).use { sink ->
            sink.writeCount(sizes.size)
            source.inputStream().use { input ->
                for (size in sizes) {
                    var at = 0
                    while (at < size) {
                        val read = input.read(matcher.keys, at, size - at)
                        if (read <= 0) throw IOException("Incomplete domain block")
                        at += read
                    }
                    matcher.write(size, sink)
                }
                if (input.read() != -1) throw IOException("Unexpected trailing domain data")
            }
        }
    }

    // Read each domain backwards. A negative cursor marks the first key of a
    // trie node. Bucket its keys by the next byte and visit children in byte
    // order. Duplicate keys share a terminal. No per-domain strings or nodes.
    private class Matcher(size: Int, capacity: Int) {
        val keys = ByteArray(size)
        private val offsets = IntArray(capacity)
        private val scratch = IntArray(capacity)
        private val counts = IntArray(128)
        private val alphabet = IntArray(128)
        private val labels = ByteArray(size)
        private val leaves = Bits(size + 1)
        private val branches = Bits(2 * size + 1)

        fun write(size: Int, out: OutputStream) {
            var length = 0
            var start = 0
            while (start < size) {
                val suffix = keys[start].toInt() == '+'.code
                val domain = start + if (suffix) 2 else 5
                if (domain >= size || length >= offsets.size) throw IOException("Invalid domain row")
                keys[domain - 1] = if (suffix) 10 else 0 // sing-box root-label marker
                if (suffix) keys[start] = 0
                var end = domain
                while (end < size && keys[end].toInt() != 10) {
                    val c = keys[end].toInt()
                    if (c in 65..90) keys[end] = (c + 32).toByte()
                    end++
                }
                if (end == size || end == domain) throw IOException("Incomplete domain key")
                offsets[length++] = end - 1
                start = end + 1
            }
            var current = offsets
            var next = scratch
            current[0] = current[0] or Int.MIN_VALUE
            var nodes = 0
            var edges = 0
            while (length > 0) {
                var first = 0
                var written = 0
                while (first < length) {
                    var end = first
                    var distinct = 0
                    do {
                        val label = keys[current[end++] and Int.MAX_VALUE].toInt()
                        if (label == 0) {
                            leaves.set(nodes)
                        } else if (counts[label]++ == 0) {
                            alphabet[distinct++] = label
                        }
                    } while (end < length && current[end] >= 0)
                    if (distinct > 1) alphabet.sort(0, distinct)
                    for (i in 0 until distinct) {
                        val label = alphabet[i]
                        labels[edges++] = label.toByte()
                        written += counts[label]
                        counts[label] = written
                    }
                    branches.set(nodes + edges)
                    nodes++
                    for (i in first until end) {
                        val cursor = current[i] and Int.MAX_VALUE
                        val label = keys[cursor].toInt()
                        if (label != 0) next[--counts[label]] = cursor - 1
                    }
                    for (i in 0 until distinct) {
                        val label = alphabet[i]
                        val index = counts[label]
                        next[index] = next[index] or Int.MIN_VALUE
                        counts[label] = 0
                    }
                    first = end
                }
                length = written
                val old = current
                current = next
                next = old
            }
            out.write(byteArrayOf(0, 2, 0)) // default rule, domain item, matcher v0
            leaves.write(out, nodes)
            branches.write(out, nodes + edges)
            out.writeCount(edges)
            out.write(labels, 0, edges)
            out.write(255)
            out.write(0)
        }
    }

    private class Bits(capacity: Int) {
        private val bytes = ByteArray((capacity + 63) / 64 * 8)

        fun set(bit: Int) {
            // Bits are numbered from the low end of each big-endian word.
            val index = (bit ushr 3) xor 7
            bytes[index] = (bytes[index].toInt() or (1 shl (bit and 7))).toByte()
        }

        fun write(out: OutputStream, length: Int) {
            val words = (length + 63) / 64
            out.writeCount(words)
            out.write(bytes, 0, words * 8)
            bytes.fill(0, 0, words * 8)
        }
    }
}

private fun OutputStream.writeCount(count: Int) {
    var remaining = count
    while (remaining >= 128) {
        write((remaining and 127) or 128)
        remaining = remaining ushr 7
    }
    write(remaining)
}
