package com.blueokanna.arcadiaplus

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream

/** Stage one immutable input for bounds checking and decoding. Document
 * providers may omit the size or return different bytes on a second open. */
internal object PickedImage {
    const val LIMIT = 16 * 1024 * 1024
    class TooLarge : IOException()

    fun copy(context: Context, uri: Uri): File {
        require(uri.scheme == ContentResolver.SCHEME_CONTENT)
        val destination = File.createTempFile("image-import-", ".img", context.cacheDir)
        var complete = false
        try {
            val input = context.contentResolver.openInputStream(uri) ?: throw IOException()
            input.use { source -> destination.outputStream().use { transfer(source, it) } }
            complete = true
            return destination
        } finally {
            if (!complete) destination.delete()
        }
    }

    fun transfer(source: InputStream, output: OutputStream) {
        val buffer = ByteArray(64 * 1024)
        var remaining = LIMIT
        while (true) {
            val count = source.read(buffer, 0, minOf(buffer.size, remaining + 1))
            if (count == -1) break
            if (count <= 0) throw IOException()
            if (count > remaining) throw TooLarge()
            output.write(buffer, 0, count)
            remaining -= count
        }
        if (remaining == LIMIT) throw IOException()
    }
}
