package com.blueokanna.arcadiaplus

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class GeoIpAssetTest {
    @get:Rule val folder = TemporaryFolder()

    private fun archive(bytes: ByteArray, name: String = "assets/flutter_assets/assets/Country.mmdb"): File {
        val apk = folder.newFile()
        ZipOutputStream(apk.outputStream()).use {
            it.putNextEntry(ZipEntry(name))
            it.write(bytes)
            it.closeEntry()
        }
        return apk
    }

    // The host JVM has no Android Os implementation. Use its atomic filesystem operation.
    private fun install(apk: File) = GeoIpAsset.install(apk, folder.root) { source, target ->
        Files.move(
            Path.of(source), Path.of(target),
            StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING,
        )
    }

    @Test fun verifiesMultipleChunksAndRepairsSameSizeCorruption() {
        val content = ByteArray(145_003) { it.toByte() }
        val apk = archive(content)
        val target = File(checkNotNull(install(apk)))
        assertArrayEquals(content, target.readBytes())
        target.setLastModified(1_000_000L)
        val modified = target.lastModified()
        install(apk)
        assertEquals(modified, target.lastModified())
        target.writeBytes(ByteArray(content.size))
        install(apk)
        assertArrayEquals(content, target.readBytes())
        assertEquals(listOf(target.name), target.parentFile!!.list()!!.toList())
    }

    @Test fun failedReplacementPreservesDatabaseAndRemovesTemporaryFile() {
        val original = byteArrayOf(1, 2)
        val target = File(checkNotNull(install(archive(original))))
        val update = archive(byteArrayOf(2, 1))
        val failure = IOException("Rename failed")

        val thrown = assertThrows(IOException::class.java) {
            GeoIpAsset.install(update, folder.root) { _, _ -> throw failure }
        }

        assertEquals(failure, thrown)
        assertArrayEquals(original, target.readBytes())
        assertEquals(listOf(target.name), target.parentFile!!.list()!!.toList())
    }

    @Test fun replacedAssetIsDetectedEvenWhenLengthIsUnchanged() {
        val target = File(checkNotNull(install(archive(byteArrayOf(1, 2)))))
        val updated = byteArrayOf(2, 1)
        install(archive(updated))
        assertArrayEquals(updated, target.readBytes())
        assertNull(install(archive(updated, "unrelated")))
        assertArrayEquals(updated, target.readBytes())
    }
}
