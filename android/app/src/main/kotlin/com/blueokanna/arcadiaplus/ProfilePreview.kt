package com.blueokanna.arcadiaplus

import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.security.MessageDigest

/** Read an indexed, app-owned profile for the node page or resolver. Only
 * the retained bytes cross the Flutter channel. Never used to start a VPN. */
internal object ProfilePreview {
    private val allowed = Regex("[A-Za-z0-9][A-Za-z0-9_-]{0,127}\\.(?:yaml|[1-9][0-9]{0,18}\\.nodes)")
    private val sha = Regex("[0-9a-f]{64}")
    private const val MAX_PREVIEW = 512 * 1024
    private const val MAX_SOURCE = 16 * 1024 * 1024

    fun read(files: File, name: String, head: Int, tail: Int, digest: String): ByteArray? {
        if (!allowed.matches(name) || !sha.matches(digest) || head !in 1..MAX_PREVIEW ||
            tail !in 0..(MAX_PREVIEW - head)) return null
        try {
            val directory = File(files.canonicalFile, "profiles")
            val source = File(directory, name)
            if (source.canonicalFile != source || !source.isFile) return null
            RandomAccessFile(source, "r").use { input ->
                val size = input.length()
                if (size > MAX_SOURCE || size <= head + tail) return null
                val kept = ByteArray(head + 3 + tail)
                val hash = MessageDigest.getInstance("SHA-256")
                hash.update("$head:$tail:".toByteArray(Charsets.US_ASCII))
                input.readFully(kept, 0, head)
                hash.update(kept, 0, head)
                " []".toByteArray().copyInto(kept, head)
                val buffer = ByteArray(64 * 1024)
                var remaining = size.toInt() - head - tail
                while (remaining > 0) {
                    val count = minOf(buffer.size, remaining)
                    input.readFully(buffer, 0, count)
                    hash.update(buffer, 0, count)
                    remaining -= count
                }
                input.readFully(kept, head + 3, tail)
                hash.update(kept, head + 3, tail)
                val expected = ByteArray(32) { digest.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
                if (input.read() != -1 || !MessageDigest.isEqual(hash.digest(), expected)) return null
                return kept
            }
        } catch (_: IOException) {
            return null
        }
    }
}
