package com.blueokanna.arcadiaplus

import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.security.MessageDigest
import java.util.zip.InflaterInputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class DomainRuleFileTest {
    @get:Rule val folder = TemporaryFolder()
    private val files by lazy { folder.newFolder("files") }
    private val cache by lazy { folder.newFolder("cache") }

    private fun stage(root: File = files): File =
        File(root, "rule-providers/a_1/incoming-abC901").apply { mkdirs() }

    private fun sha(bytes: ByteArray): String =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    @Test fun stagesPrivateFilesAndDigestsOnlyRuleArtifacts() {
        val dir = stage()
        val source = File(cache, "domains.yaml")
        val staged = File(dir, "source")
        for (size in listOf(0, 1, 3, 4, 65536, 131079)) {
            val bytes = ByteArray(size) { (it * 103).toByte() }
            source.writeBytes(bytes)
            val header = RuleFileIO.stage(files, cache, source, dir)
            assertArrayEquals(bytes.copyOf(minOf(size, 4)), header)
            assertArrayEquals(bytes, staged.readBytes())
            val expected = sha(bytes)
            assertEquals(expected, RuleFileIO.digest(files, cache, staged))
            assertNull(RuleFileIO.digest(files, cache, source))
            for (suffix in listOf(expected, expected.take(16))) {
                val published = File(dir.parentFile, "provider-1.$suffix.rules")
                staged.copyTo(published)
                assertEquals(expected, RuleFileIO.digest(files, cache, published))
                published.delete()
            }
            staged.delete()
        }
    }

    @Test fun refusesOversizedOrForeignFilesAndNeverOverwritesAStagedSource() {
        val dir = stage(File(cache, "nested"))
        val target = File(dir, "source")
        val outer = folder.newFile("outside.txt")
        val input = File(files, "local.txt")
        input.writeText("hello")
        assertNull(RuleFileIO.stage(files, cache, outer, dir))
        assertNull(RuleFileIO.stage(files, cache, input, stage(folder.root)))
        assertFalse(target.exists())
        RandomAccessFile(input, "rw").use { it.setLength(RuleFileIO.LIMIT.toLong() + 1) }
        assertThrows(IOException::class.java) { RuleFileIO.stage(files, cache, input, dir) }
        assertFalse(target.exists())
        target.writeText("saved")
        assertThrows(IOException::class.java) { RuleFileIO.stage(files, cache, input, dir) }
        assertEquals("saved", target.readText())
        assertNull(RuleFileIO.digest(files, cache, File(dir.parentFile, "one.meta.json")))
        assertNull(RuleFileIO.digest(files, cache, File(dir.parentFile, "one.abcd.rules")))
        assertNull(RuleFileIO.digest(files, cache, File(files, "one.0123456789abcdef.rules")))
    }

    @Test fun indexedFileMatchesPortableEncoderAcrossThreeBlocks() {
        val dir = stage()
        File(dir, "source").bufferedWriter().use { out ->
            repeat(150000) { i ->
                out.write(when (i % 7) {
                    0 -> "x\n"
                    1 -> "+.x\n"
                    2 -> "${i % 73}.X\n"
                    3 -> "+.Z$i.abc.example\n"
                    4 -> "_.${i % 28}.x\n"
                    else -> "node-$i.budget.test\n"
                })
            }
            out.write("+.localhost")
        }
        val result = DomainRuleFile.prepare(files, cache, dir)!!
        val bytes = File(dir, "rules").readBytes()
        assertEquals(150001, result["entries"])
        assertEquals(sha(bytes), result["digest"])
        assertEquals(listOf<Byte>(83, 82, 83, 1), bytes.take(4))
        val body = InflaterInputStream(bytes.inputStream(4, bytes.size - 4)).use { it.readBytes() }
        assertEquals(3, body[0].toInt())
        // Also asserted by test/domain_ruleset_encoder_test.dart. Compression
        // libraries may produce different deflate streams for the same index.
        assertEquals("fe0bf73964b5ae9a40660980ecbe12b4155bfd49562e43ab1bb0d1b645a4d2ce", sha(body))
        assertFalse(File(dir, "rules.srs").exists())
    }

    @Test fun onlyPackAtThresholdAndKeepExistingFiles() {
        val dir = stage()
        val source = File(dir, "source")
        val output = File(dir, "rules")
        source.writeText("a\n".repeat(32767))
        val result = DomainRuleFile.prepare(files, cache, dir)!!
        assertEquals(sha("full:a\n".repeat(32767).toByteArray()), result["digest"])
        assertEquals(sha(output.readBytes()), result["digest"])
        output.delete()
        source.appendText("+.a\n")
        val occupied = File(dir, "rules.srs").apply { writeText("existing") }
        assertThrows(IOException::class.java) { DomainRuleFile.prepare(files, cache, dir) }
        assertEquals("existing", occupied.readText())
        occupied.delete()
        output.delete()
        assertEquals(32768, DomainRuleFile.prepare(files, cache, dir)!!["entries"])
        assertEquals(listOf<Byte>(83, 82, 83, 1), output.readBytes().take(4))
    }

    @Test fun streamsAcrossBlocksWithoutConvertingExactMatchesToSuffixes() {
        val dir = stage()
        File(dir, "source").bufferedWriter().use { stream ->
            stream.write("# source\r\npayload:\r\n")
            repeat(150_000) { stream.write("  - 'node-$it.budget.test'\r\n") }
            stream.write("  - +.example.com\n  - \"full:Exact.EXAMPLE.\"\n  - '+.localhost'")
        }
        assertEquals(150003, DomainRuleFile.normalize(files, cache, dir))
        File(dir, "rules").bufferedReader().use { stream ->
            repeat(150_000) { assertEquals("full:node-$it.budget.test", stream.readLine()) }
            assertEquals("+.example.com", stream.readLine())
            assertEquals("full:Exact.EXAMPLE", stream.readLine())
            assertEquals("+.localhost", stream.readLine())
            assertNull(stream.readLine())
        }
    }

    @Test fun acceptsPlainListsInPrivateTemporaryStorage() {
        val dir = stage(File(cache, "work"))
        File(dir, "source").writeText("HOST.\n+.srv.test.\n_full.local\nfull:abc.123\n")
        assertEquals(4, DomainRuleFile.normalize(files, cache, dir))
        assertEquals("full:HOST\n+.srv.test\nfull:_full.local\nfull:abc.123\n", File(dir, "rules").readText())
    }

    @Test fun ambiguousOrInvalidInputDiscardsTheEntireStagedPrefix() {
        val dir = stage()
        val source = File(dir, "source")
        val prefix = "payload:\n" + "- one.example\n".repeat(6000)
        for (item in listOf(
            "null", "123", "true", "*.one.example", "'.only.example'", "regexp:abc", "'bad..host'",
            "'bad-.host'", "'bad\u0000host'", "'bad\rhost'", "'a.${"b".repeat(64)}'", "[one, two]",
            "'${"foo".repeat(500)}'", "'例子.test'", "${"a.".repeat(127)}org", "\"one\\u002etest\"",
            "one.example # comment", "&host one.example", "foo.example\n  - second.example",
        )) {
            source.writeText("$prefix- $item\n")
            assertNull(item, DomainRuleFile.normalize(files, cache, dir))
            assertFalse(File(dir, "rules").exists())
        }
    }

    @Test fun noWritesOutsideStagingOrOverExistingFiles() {
        for (dir in listOf(stage(folder.root), File(files, "incoming-abC901"))) {
            dir.mkdirs()
            File(dir, "source").writeText("one.example")
            assertNull(DomainRuleFile.normalize(files, cache, dir))
            assertFalse(File(dir, "rules").exists())
        }
        val dir = stage()
        val source = File(dir, "source")
        source.writeText("one.example")
        val output = File(dir, "rules")
        output.writeText("existing")
        assertThrows(IOException::class.java) { DomainRuleFile.normalize(files, cache, dir) }
        assertEquals("existing", output.readText())
        output.delete()
        RandomAccessFile(source, "rw").use { it.setLength(32L * 1024 * 1024 + 1) }
        assertThrows(IOException::class.java) { DomainRuleFile.normalize(files, cache, dir) }
        assertFalse(output.exists())
    }
}
