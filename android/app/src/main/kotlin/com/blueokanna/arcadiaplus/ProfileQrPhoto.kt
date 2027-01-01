package com.blueokanna.arcadiaplus

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorSpace
import android.graphics.ImageDecoder
import android.graphics.PorterDuff
import android.os.Build
import androidx.annotation.RequiresApi
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.common.InputImage
import java.io.File
import java.io.IOException
import kotlin.math.roundToInt

/** This runs on the image worker after the preview camera has stopped. Only
 * text crosses the Flutter channel. The bundled scanner works offline. */
internal object ProfileQrPhoto {
    private const val EDGE = 1600

    fun target(width: Int, height: Int): Pair<Int, Int> {
        require(width in 1..8192 && height in 1..8192 && width * height <= 24_000_000)
        val scale = minOf(1.0, EDGE.toDouble() / maxOf(width, height))
        return maxOf(1, (width * scale).roundToInt()) to maxOf(1, (height * scale).roundToInt())
    }

    fun sampleSize(width: Int, height: Int): Int {
        target(width, height)
        var sample = 1
        while (maxOf(width, height) > EDGE * sample) sample *= 2
        return sample
    }

    @RequiresApi(28)
    private fun decode(file: File): Bitmap =
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
            val (width, height) = target(info.size.width, info.size.height)
            decoder.setTargetSize(width, height)
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            decoder.isMutableRequired = true
            decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
        }

    private fun decodeLegacy(file: File): Bitmap {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, options)
        options.inSampleSize = sampleSize(options.outWidth, options.outHeight)
        options.inJustDecodeBounds = false
        options.inMutable = true
        options.inScaled = false
        return BitmapFactory.decodeFile(file.path, options) ?: throw IOException()
    }

    fun scan(file: File): List<String> {
        val image = if (Build.VERSION.SDK_INT >= 28) decode(file) else decodeLegacy(file)
        try {
            require(image.width in 1..EDGE && image.height in 1..EDGE)
            if (image.hasAlpha()) {
                Canvas(image).drawColor(Color.WHITE, PorterDuff.Mode.DST_OVER)
                image.setHasAlpha(false)
            }
            val options = BarcodeScannerOptions.Builder().setBarcodeFormats(Barcode.FORMAT_QR_CODE).build()
            val scanner = BarcodeScanning.getClient(options)
            try {
                fun read(): List<String> {
                    val codes = Tasks.await(scanner.process(InputImage.fromBitmap(image, 0)))
                    return codes.asSequence().mapNotNull { it.rawValue }
                        .filter { it.length in 1..8192 }.distinct().take(9).toList()
                }
                val results = read()
                if (results.isNotEmpty()) return results
                // Reuse the same bitmap for light QR modules on dark backgrounds.
                val row = IntArray(image.width)
                for (y in 0 until image.height) {
                    image.getPixels(row, 0, row.size, 0, y, row.size, 1)
                    for (i in row.indices) row[i] = row[i] xor 0x00ffffff
                    image.setPixels(row, 0, row.size, 0, y, row.size, 1)
                }
                return read()
            } finally {
                scanner.close()
            }
        } finally {
            image.recycle()
        }
    }
}
