package com.blueokanna.arcadiaplus

import java.io.File
import java.io.IOException
import java.security.MessageDigest

/** File operations for the rule worker. Never accept an output filename from a profile. */
internal object RuleFileIO {
    const val LIMIT = 32 * 1024 * 1024
    private val profile = Regex("[A-Za-z0-9_-][A-Za-z0-9._-]{0,79}")
    private val incoming = Regex("incoming-[a-zA-Z0-9_-]+")
    private val published = Regex("[A-Za-z0-9_-][A-Za-z0-9._-]{0,79}\\.(?:[0-9a-f]{16}|[0-9a-f]{64})\\.rules")

    private fun isProfile(files: File, cache: File, owner: File): Boolean {
        val root = owner.parentFile ?: return false
        return root.name == "rule-providers" && profile.matches(owner.name) &&
            (root.parentFile == files.canonicalFile || root.startsWith(cache.canonicalFile))
    }

    fun isStaging(files: File, cache: File, directory: File): Boolean {
        val owner = directory.parentFile ?: return false
        return incoming.matches(directory.name) && isProfile(files, cache, owner)
    }

    private inline fun read(source: File, consume: (ByteArray, Int) -> Unit) {
        if (!source.isFile || source.length() > LIMIT) throw IOException("Invalid rule file")
        source.inputStream().use { input ->
            val block = ByteArray(65536)
            var remaining = LIMIT
            while (true) {
                val count = input.read(block)
                if (count < 0) break
                if (count > remaining) throw IOException("Oversized rule file")
                remaining -= count
                consume(block, count)
            }
        }
    }

    /** Only local file providers reach this method. External documents keep
     * their platform-specific reader. The return value is the format signature. */
    fun stage(files: File, cache: File, source: File, staging: File): ByteArray? {
        val directory = staging.canonicalFile
        if (!isStaging(files, cache, directory)) return null
        val input = source.canonicalFile
        if (!input.startsWith(files.canonicalFile) && !input.startsWith(cache.canonicalFile)) return null
        val target = File(directory, "source")
        if (!target.createNewFile()) throw IOException("Rule source already staged")
        var complete = false
        try {
            val signature = ByteArray(4)
            var size = 0
            target.outputStream().use { output ->
                read(input) { bytes, count ->
                    if (size < signature.size) {
                        val take = minOf(signature.size - size, count)
                        bytes.copyInto(signature, size, 0, take)
                        size += take
                    }
                    output.write(bytes, 0, count)
                }
            }
            complete = true
            return signature.copyOf(size)
        } finally {
            if (!complete) target.delete()
        }
    }

    fun digest(files: File, cache: File, file: File): String? {
        val parent = file.parentFile?.canonicalFile ?: return null
        val allowed = if (file.name == "source") isStaging(files, cache, parent)
            else published.matches(file.name) && isProfile(files, cache, parent)
        if (!allowed || file.canonicalFile != File(parent, file.name)) return null
        val hash = MessageDigest.getInstance("SHA-256")
        read(file) { block, count -> hash.update(block, 0, count) }
        return hex(hash)
    }

    fun hex(hash: MessageDigest): String = buildString(64) {
        val digits = "0123456789abcdef"
        for (b in hash.digest()) {
            append(digits[(b.toInt() ushr 4) and 15])
            append(digits[b.toInt() and 15])
        }
    }
}
