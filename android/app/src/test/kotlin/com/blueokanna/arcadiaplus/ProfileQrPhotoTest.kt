package com.blueokanna.arcadiaplus

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class ProfileQrPhotoTest {
    @Test fun dimensionsAreCheckedBeforeAllocation() {
        assertEquals(320 to 320, ProfileQrPhoto.target(320, 320))
        assertEquals(1600 to 1067, ProfileQrPhoto.target(6000, 4000))
        assertEquals(1 to 1600, ProfileQrPhoto.target(1, 8192))
        for ((width, height) in listOf(0 to 320, 1 to -1, 8193 to 1, 6000 to 4001, Int.MAX_VALUE to 32)) {
            assertThrows(IllegalArgumentException::class.java) { ProfileQrPhoto.target(width, height) }
        }
    }

    @Test fun oldDecodersUseBoundedPowerOfTwoSamples() {
        for ((width, sample) in listOf(1600 to 1, 1601 to 2, 3199 to 2, 3201 to 4, 8192 to 8)) {
            assertEquals(sample, ProfileQrPhoto.sampleSize(width, 960))
            assertEquals(sample, ProfileQrPhoto.sampleSize(960, width))
        }
    }

    @Test fun copiesTheSelectedImageWithoutRelyingOnAnAdvertisedLength() {
        val bytes = ByteArray(65539) { it.toByte() }
        val output = ByteArrayOutputStream()
        PickedImage.transfer(ByteArrayInputStream(bytes), output)
        assertArrayEquals(bytes, output.toByteArray())
        assertThrows(IOException::class.java) {
            PickedImage.transfer(ByteArrayInputStream(byteArrayOf()), output)
        }
    }

    @Test fun stopsAfterTheFirstBytePastTheLimit() {
        var remaining = PickedImage.LIMIT
        val source = object : InputStream() {
            override fun read(): Int = error("Only bulk reads are allowed")
            override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
                check(bytes.size <= 65536 && length <= bytes.size)
                if (remaining == 0) return -1
                val count = minOf(remaining, length)
                remaining -= count
                return count
            }
        }
        var written = 0
        val sink = object : OutputStream() {
            override fun write(value: Int) = error("Only bulk writes are allowed")
            override fun write(bytes: ByteArray, offset: Int, length: Int) { written += length }
        }
        PickedImage.transfer(source, sink)
        assertEquals(PickedImage.LIMIT, written)
        remaining = PickedImage.LIMIT + 100
        written = 0
        assertThrows(PickedImage.TooLarge::class.java) { PickedImage.transfer(source, sink) }
        assertEquals(PickedImage.LIMIT, written)
        assertEquals(99, remaining)
    }
}
