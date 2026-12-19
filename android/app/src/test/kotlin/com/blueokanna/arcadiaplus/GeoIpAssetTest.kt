package com.blueokanna.arcadiaplus

import java.io.File
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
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

    @Test fun verifiesMultipleChunksAndRepairsSameSizeCorruption() {
        val content = ByteArray(145_003) { it.toByte() }
        val apk = archive(content)
        val target = File(checkNotNull(GeoIpAsset.install(apk, folder.root)))
        assertArrayEquals(content, target.readBytes())
        target.setLastModified(1_000_000L)
        val modified = target.lastModified()
        GeoIpAsset.install(apk, folder.root)
        assertEquals(modified, target.lastModified())
        target.writeBytes(ByteArray(content.size))
        GeoIpAsset.install(apk, folder.root)
        assertArrayEquals(content, target.readBytes())
        assertEquals(listOf(target.name), target.parentFile!!.list()!!.toList())
    }

    @Test fun replacedAssetIsDetectedEvenWhenLengthIsUnchanged() {
        val target = File(checkNotNull(GeoIpAsset.install(archive(byteArrayOf(1, 2)), folder.root)))
        val updated = byteArrayOf(2, 1)
        GeoIpAsset.install(archive(updated), folder.root)
        assertArrayEquals(updated, target.readBytes())
        assertNull(GeoIpAsset.install(archive(updated, "unrelated"), folder.root))
        assertArrayEquals(updated, target.readBytes())
    }
}
