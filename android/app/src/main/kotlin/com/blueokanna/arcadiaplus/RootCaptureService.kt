package com.blueokanna.arcadiaplus

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.ResultReceiver
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.IntentCompat
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** Keeps the user-requested listener in a foreground process after VpnService stops. */
class RootCaptureService : Service() {
    companion object {
        private const val TAG = "ArcadiaPlusRoot"
        private const val CHANNEL = "root_tcp"
        private const val REPLY = "foregroundReady"
        private const val NOTIFICATION = 2

        // Called on the session worker. Never take the session lock in onStartCommand.
        fun acquire(context: Context): Boolean {
            val completed = CountDownLatch(1)
            var started = false
            val reply = object : ResultReceiver(null) {
                override fun onReceiveResult(resultCode: Int, resultData: Bundle?) {
                    started = resultCode == 1
                    completed.countDown()
                }
            }
            val intent = Intent(context, RootCaptureService::class.java).putExtra(REPLY, reply)
            try {
                val component = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                if (component == null) return false
                if (completed.await(5, TimeUnit.SECONDS) && started) return true
            } catch (error: InterruptedException) {
                Thread.currentThread().interrupt()
            } catch (error: RuntimeException) {
                Log.w(TAG, "Cannot start the TCP proxy service", error)
            }
            release(context)
            return false
        }

        fun release(context: Context) {
            context.stopService(Intent(context, RootCaptureService::class.java))
        }
    }

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val reply = intent?.let { IntentCompat.getParcelableExtra(it, REPLY, ResultReceiver::class.java) }
        if (reply == null) {
            stopSelfResult(startId)
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                getSystemService(NotificationManager::class.java).createNotificationChannel(
                    NotificationChannel(CHANNEL, getString(R.string.root_channel), NotificationManager.IMPORTANCE_LOW),
                )
            }
            val open = PendingIntent.getActivity(
                this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val notification = NotificationCompat.Builder(this, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_arcadia)
                .setContentTitle("ArcadiaPlus")
                .setContentText(getString(R.string.root_notification))
                .setContentIntent(open)
                .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
                .setCategory(NotificationCompat.CATEGORY_SERVICE)
                .setOngoing(true).setSilent(true).setShowWhen(false).build()
            startForeground(NOTIFICATION, notification)
            reply.send(1, null)
        } catch (error: RuntimeException) {
            Log.w(TAG, "Foreground TCP proxy unavailable", error)
            reply.send(0, null)
            stopSelfResult(startId)
        }
        return START_NOT_STICKY
    }
}
