package com.blueokanna.arcadiaplus

import android.app.WallpaperManager
import android.content.Context
import android.net.Uri
import android.os.Build
import android.view.HapticFeedbackConstants
import java.io.File
import java.io.IOException

internal object DeviceAppearance {
    private const val MAX_WALLPAPER_BYTES = 16 * 1024 * 1024

    fun copyWallpaper(context: Context, uri: Uri): String {
        val destination = File.createTempFile("wallpaper-import-", ".img", context.cacheDir)
        try {
            val input = context.contentResolver.openInputStream(uri)
                ?: throw IOException("Wallpaper image is unavailable")
            input.use { source ->
                destination.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    var remaining = MAX_WALLPAPER_BYTES
                    while (true) {
                        val count = source.read(buffer, 0, minOf(buffer.size, remaining + 1))
                        if (count == -1) break
                        require(count <= remaining) { "Wallpaper image is too large" }
                        output.write(buffer, 0, count)
                        remaining -= count
                    }
                }
            }
            return destination.absolutePath
        } catch (error: Exception) {
            destination.delete()
            throw error
        }
    }

    fun wallpaperColor(context: Context): Long? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O_MR1) return null
        return try {
            WallpaperManager.getInstance(context)
                .getWallpaperColors(WallpaperManager.FLAG_SYSTEM)
                ?.primaryColor?.toArgb()?.toLong()?.and(0xffffffffL)
        } catch (_: RuntimeException) {
            null
        }
    }

    fun feedback(activity: MainActivity, kind: String) {
        val view = activity.window.decorView
        if (!view.hasWindowFocus()) return
        val effect = when (kind) {
            "scroll" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                HapticFeedbackConstants.SEGMENT_FREQUENT_TICK
            } else HapticFeedbackConstants.CLOCK_TICK
            "action" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                HapticFeedbackConstants.CONFIRM
            } else HapticFeedbackConstants.VIRTUAL_KEY
            "selection" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                HapticFeedbackConstants.SEGMENT_TICK
            } else HapticFeedbackConstants.CLOCK_TICK
            else -> return
        }
        view.performHapticFeedback(effect)
    }
}
