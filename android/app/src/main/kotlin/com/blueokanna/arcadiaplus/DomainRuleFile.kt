package com.blueokanna.arcadiaplus

import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.security.DigestOutputStream
import java.security.MessageDigest

/** Streams simple domain providers in private staging directories. Other YAML,
 * wildcard patterns and mixed rule sets go through the full parser, from byte 0. */
internal object DomainRuleFile {
    private const val LIMIT = RuleFileIO.LIMIT
    private const val MAX_ENTRIES = 1 shl 21
    private val exact = "full:".toByteArray()
    private val suffix = "+.".toByteArray()
    private val header = "payload:".toByteArray()

    fun prepare(files: File, cache: File, staging: File): Map<String, Any>? {
        val directory = staging.canonicalFile
        val index = DomainRuleIndex()
        val count = normalize(files, cache, directory, index) ?: return null
        val text = File(directory, "rules")
        val digest = MessageDigest.getInstance("SHA-256")
        if (count >= 32768) {
            val packed = File(directory, "rules.srs")
            if (!packed.createNewFile()) throw IOException("Rule index already exists")
            try {
                DigestOutputStream(packed.outputStream(), digest).buffered(65536).use {
                    index.encode(text, it)
                }
                // File.renameTo cannot replace an existing file on Windows.
                // Only the private staging copy is disposable here. Publication
                // to the profile cache happens after prepare returns.
                if (packed.length() !in 1L..LIMIT.toLong() || !text.delete() || !packed.renameTo(text)) {
                    throw IOException("Cannot install staged domain index")
                }
            } finally {
                if (packed.exists()) packed.delete()
            }
        } else {
            text.inputStream().use { input ->
                val block = ByteArray(65536)
                while (true) {
                    val read = input.read(block)
                    if (read < 0) break
                    digest.update(block, 0, read)
                }
            }
        }
        return mapOf("entries" to count, "digest" to RuleFileIO.hex(digest))
    }

    fun normalize(files: File, cache: File, staging: File, index: DomainRuleIndex? = null): Int? {
        val directory = staging.canonicalFile
        if (!RuleFileIO.isStaging(files, cache, directory)) return null
        val input = File(directory, "source")
        val output = File(directory, "rules")
        if (input.canonicalFile != input || !input.isFile || input.length() > LIMIT ||
            !output.createNewFile()
        ) throw IOException("Invalid rule staging files")

        var complete = false
        try {
            val parser = Parser(index)
            input.inputStream().use { source ->
                output.outputStream().buffered(65536).use { sink ->
                    val block = ByteArray(65536)
                    val line = ByteArray(1024)
                    var length = 0
                    var size = 0
                    while (true) {
                        val n = source.read(block)
                        if (n < 0) break
                        size += n
                        if (size > LIMIT) throw IOException("Oversized rule source")
                        for (i in 0 until n) {
                            val b = block[i].toInt()
                            if (b == 10) {
                                if (!parser.accept(line, length, sink)) return null
                                length = 0
                            } else {
                                if (b <= 0 || length == line.size) return null
                                line[length++] = block[i]
                            }
                        }
                    }
                    if (length != 0 && !parser.accept(line, length, sink)) return null
                }
            }
            if (parser.entries == 0) return null
            complete = true
            return parser.entries
        } finally {
            if (!complete && !output.delete()) throw IOException("Cannot discard partial rules")
        }
    }

    private class Parser(private val index: DomainRuleIndex?) {
        var entries = 0
            private set
        private var written = 0
        private var yaml = false
        private var indent = -1

        fun accept(bytes: ByteArray, length: Int, output: OutputStream): Boolean {
            var end = length
            if (end > 0 && bytes[end - 1].toInt() == 13) end--
            var start = 0
            while (start < end && bytes[start].toInt() == 32) start++
            if (start == end) return true
            for (i in start until end) if (bytes[i].toInt() == 13) return false
            if (bytes[start].toInt() == '#'.code) return true
            if (!yaml && entries == 0 && start == 0 && end == header.size &&
                matches(bytes, start, end, header)
            ) {
                yaml = true
                return true
            }
            var plainYaml = false
            if (yaml) {
                if (indent >= 0 && indent != start) return false
                indent = start
                if (end - start < 3 || bytes[start].toInt() != '-'.code ||
                    bytes[start + 1].toInt() != 32
                ) return false
                start += 2
                val quote = bytes[start].toInt()
                if (quote == '\''.code || quote == '"'.code) {
                    if (end - start < 3 || bytes[end - 1].toInt() != quote) return false
                    start++
                    end--
                } else {
                    plainYaml = true
                }
            }
            val isSuffix = matches(bytes, start, end, suffix)
            if (isSuffix) start += suffix.size
            if (!plainYaml) {
                if (!isSuffix && matches(bytes, start, end, exact)) start += exact.size
                if (end > start && bytes[end - 1].toInt() == '.'.code) end--
            }
            if (end - start !in 1..253) return false
            var label = start
            var lettersOnly = true
            for (i in start..end) {
                val c = if (i == end) '.'.code else bytes[i].toInt()
                when (c) {
                    '.'.code -> {
                        if (i - label !in 1..63 || bytes[i - 1].toInt() == '-'.code) return false
                        // Only unambiguously string-valued plain YAML scalars.
                        if (plainYaml && i == end &&
                            (label == start || !lettersOnly || i - label < 2)
                        ) return false
                        label = i + 1
                        lettersOnly = true
                    }
                    in 'a'.code..'z'.code, in 'A'.code..'Z'.code -> Unit
                    in '0'.code..'9'.code, '_'.code -> lettersOnly = false
                    '-'.code -> {
                        if (label == i) return false
                        lettersOnly = false
                    }
                    else -> return false
                }
            }
            val prefix = if (isSuffix) suffix else exact
            val size = prefix.size + end - start + 1
            written += size
            if (written > LIMIT || ++entries > MAX_ENTRIES) throw IOException("Rule limit exceeded")
            index?.add(size)
            output.write(prefix)
            output.write(bytes, start, end - start)
            output.write(10)
            return true
        }

        private fun matches(bytes: ByteArray, start: Int, end: Int, prefix: ByteArray): Boolean {
            if (end - start < prefix.size) return false
            for (i in prefix.indices) if (bytes[start + i] != prefix[i]) return false
            return true
        }
    }
}
