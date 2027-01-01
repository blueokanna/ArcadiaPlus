package com.blueokanna.arcadiaplus

import android.app.WallpaperManager
import android.content.Context
import android.os.Build
import android.view.HapticFeedbackConstants

internal object DeviceAppearance {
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
