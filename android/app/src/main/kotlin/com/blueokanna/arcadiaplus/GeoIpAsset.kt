package com.blueokanna.arcadiaplus

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.zip.CRC32
import java.util.zip.ZipFile

internal object GeoIpAsset {
    private const val ENTRY = "assets/flutter_assets/assets/Country.mmdb"

    // A split APK or a nonstandard Flutter asset layout can use the bundle loader.
    @Synchronized
    fun install(apk: File, files: File): String? = ZipFile(apk).use { archive ->
        val entry = archive.getEntry(ENTRY) ?: return null
        if (entry.size <= 0 || entry.crc < 0) throw IOException("Invalid GeoIP asset metadata")
        val directory = File(files, "geoip")
        if (!directory.isDirectory && !directory.mkdirs()) throw IOException("Cannot create GeoIP directory")
        val target = File(directory, "Country.mmdb")
        val buffer = ByteArray(64 * 1024)
        if (target.isFile && target.length() == entry.size &&
            target.inputStream().use { checksum(it, buffer) } == entry.crc
        ) return target.absolutePath

        val temporary = File.createTempFile("Country-", ".tmp", directory)
        try {
            val copied = archive.getInputStream(entry).use { input ->
                temporary.outputStream().use { output ->
                    checksum(input, buffer, output).also { output.fd.sync() }
                }
            }
            if (copied != entry.crc || temporary.length() != entry.size) {
                throw IOException("Incomplete GeoIP asset")
            }
            Files.move(
                temporary.toPath(), target.toPath(),
                StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING,
            )
            target.absolutePath
        } finally {
            temporary.delete()
        }
    }

    private fun checksum(input: InputStream, buffer: ByteArray, output: OutputStream? = null): Long {
        val crc = CRC32()
        while (true) {
            val count = input.read(buffer)
            if (count < 0) return crc.value
            crc.update(buffer, 0, count)
            output?.write(buffer, 0, count)
        }
    }
}
