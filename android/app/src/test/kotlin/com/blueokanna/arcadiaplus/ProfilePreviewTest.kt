package com.blueokanna.arcadiaplus

import java.io.File
import java.io.RandomAccessFile
import java.security.MessageDigest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ProfilePreviewTest {
    @get:Rule val folder = TemporaryFolder()

    private val head = "# 入口 🌍\r\nrules:".toByteArray()
    private val tail = "\r\nproxies: []\r\n".toByteArray()

    private fun digest(file: File, suffix: Int): String {
        val hash = MessageDigest.getInstance("SHA-256")
        hash.update("${head.size}:$suffix:".toByteArray())
        hash.update(file.readBytes())
        return hash.digest().joinToString("") { "%02x".format(it) }
    }

    @Test fun keepsUnicodeAndTrailingSectionsAcrossOneHundredThousandRules() {
        val dir = folder.newFolder("profiles")
        for (suffix in listOf(tail, byteArrayOf())) {
            val file = File(dir, if (suffix.isEmpty()) "app.yaml" else "app.7.nodes")
            file.outputStream().buffered().use { out ->
                out.write(head)
                val rule = "\r\n- DOMAIN,one.example,REJECT".toByteArray()
                repeat(100_000) { out.write(rule) }
                out.write(suffix)
            }
            val expected = digest(file, suffix.size)
            fun read(n: Int) = ProfilePreview.read(folder.root, file.name, n, suffix.size, expected)
            assertArrayEquals(head + " []".toByteArray() + suffix, read(head.size))
            assertNull(read(head.size + 1))
            RandomAccessFile(file, "rw").use { it.seek(66000); it.write(0) }
            assertNull(read(head.size))
        }
    }

    @Test fun refusesPathsOutsideProfileStorageAndInvalidBounds() {
        val dir = folder.newFolder("profiles")
        val file = File(dir, "app.yaml")
        file.writeBytes(head + " [MATCH]".toByteArray())
        val expected = digest(file, 0)
        for (name in listOf("../profiles/app.yaml", file.absolutePath, "app.0.nodes", "app.json")) {
            assertNull(ProfilePreview.read(folder.root, name, head.size, 0, expected))
        }
        for (size in listOf(-1, 0, Int.MAX_VALUE, 524289)) {
            assertNull(ProfilePreview.read(folder.root, file.name, size, 0, expected))
        }
        assertNull(ProfilePreview.read(folder.root, file.name, head.size, Int.MAX_VALUE, expected))
        RandomAccessFile(file, "rw").use { it.setLength(16L * 1024 * 1024 + 1) }
        assertNull(ProfilePreview.read(folder.root, file.name, head.size, 0, expected))
    }
}
