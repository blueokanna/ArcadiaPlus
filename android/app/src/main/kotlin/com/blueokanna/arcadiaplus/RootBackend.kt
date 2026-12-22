package com.blueokanna.arcadiaplus

import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import android.os.Process
import android.os.SystemClock
import android.util.Log
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.util.concurrent.TimeUnit

/**
 * Owns the Android root firewall transaction. Every command is assembled from
 * constants and validated numeric values. User-controlled strings never reach
 * su, iptables, or a shell.
 */
internal object RootBackend {
    private const val TAG = "ArcadiaPlusRoot"
    internal const val MAX_OUTPUT_BYTES = 64 * 1024
    private const val COMMAND_TIMEOUT_MS = 8_000L
    internal val safeToken = Regex("[A-Za-z0-9_./:+=~-]+")
    private val SU_PATHS = listOf(
        "/system/xbin/su",
        "/system/bin/su",
        "/sbin/su",
        "/vendor/bin/su",
    )
    internal val IPTABLES_PATHS = listOf(
        "/system/bin/iptables",
        "/system/xbin/iptables",
        "/sbin/iptables",
        "/vendor/bin/iptables",
    )

    @Volatile private var current: RootSession? = null

    @Synchronized
    fun session(context: Context): RootSession {
        current?.let { return it }
        val state = context.applicationContext.getSharedPreferences("root_session", Context.MODE_PRIVATE)
        return createSession(context.applicationContext, state).also { current = it }
    }

    // A cold tile must wait for the persisted cleanup marker before offering VPN consent.
    fun hasResources(): Boolean? = current?.hasResources()

    private fun createSession(context: Context, state: SharedPreferences) = RootSession(
        uid = Process.myUid(),
        findSu = { SU_PATHS.firstOrNull { File(it).canExecute() } },
        binaries = { IPTABLES_PATHS },
        execute = ::runSu,
        acquireForeground = { RootCaptureService.acquire(context) },
        releaseForeground = { RootCaptureService.release(context) },
        startListener = {
            try {
                ArcadiaPlusVpnService.nativeStartRootTransparentProxy()
            } catch (error: LinkageError) {
                Log.e(TAG, "Cannot load Corduit transparent listener", error)
                -1
            }
        },
        stopListener = {
            try {
                ArcadiaPlusVpnService.nativeStopRootTransparentProxy()
            } catch (error: LinkageError) {
                Log.e(TAG, "Cannot stop Corduit transparent listener", error)
                false
            }
        },
        savePendingBinary = { binary -> state.edit().putString("pending_binary", binary).commit() },
        pendingBinary = state.getString("pending_binary", null),
        startDns = { try { ArcadiaPlusVpnService.nativeStartRootDns() } catch (_: LinkageError) { -1 } },
        stopDns = { try { ArcadiaPlusVpnService.nativeStopRootDns() } catch (_: LinkageError) { false } },
        classifier = appProcess(context.applicationInfo.sourceDir, "ClassifierLoader"),
        openLease = { su, journal ->
            appProcess(context.applicationInfo.sourceDir, "RootLeaseMain")?.let { entry ->
                RootCommandLease.open(su, entry, Process.myUid(), journal)
            }
        },
        peerUid = {
            try {
                context.packageManager.getPackageUid("com.tailscale.ipn", 0)
            } catch (_: android.content.pm.PackageManager.NameNotFoundException) { null }
        },
    )

    internal fun appProcess(apk: String?, entry: String): String? {
        if (apk == null || !apk.startsWith("/data/app/") || !apk.endsWith("/base.apk") ||
            apk.contains(':') || apk.contains("..") || !safeToken.matches(apk)) return null
        val bits = if (Process.is64Bit()) "64" else "32"
        return "CLASSPATH=$apk /system/bin/app_process$bits /system/bin com.blueokanna.arcadiaplus.$entry"
    }

    private fun runSu(su: String, command: String): String? {
        require(command.split(' ').all(safeToken::matches))
        return runCommand(ProcessBuilder(su, "-c", command))
    }

    internal fun runCommand(builder: ProcessBuilder): String? {
        val process = try {
            builder.redirectErrorStream(true).start()
        } catch (_: Exception) {
            return null
        }
        val output = LimitedReader(process.inputStream)
        val reader = Thread(output, "arcadiaplus-root-output").apply { isDaemon = true }
        try {
            process.outputStream.close()
            reader.start()
            if (!awaitExit(process) || process.exitValue() != 0) return null
            reader.join(500)
            return if (reader.isAlive) null else output.text
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            return null
        } catch (_: java.io.IOException) {
            return null
        } finally {
            if (Build.VERSION.SDK_INT >= 26) {
                if (process.isAlive) process.destroyForcibly()
            } else {
                process.destroy()
            }
            try {
                process.inputStream.close()
            } catch (error: java.io.IOException) {
                Log.w(TAG, "Cannot close root command output", error)
            }
        }
    }

    private fun awaitExit(process: java.lang.Process): Boolean {
        if (Build.VERSION.SDK_INT >= 26) return process.waitFor(COMMAND_TIMEOUT_MS, TimeUnit.MILLISECONDS)
        val deadline = SystemClock.elapsedRealtime() + COMMAND_TIMEOUT_MS
        while (SystemClock.elapsedRealtime() < deadline) {
            try {
                process.exitValue()
                return true
            } catch (_: IllegalThreadStateException) {
                Thread.sleep(25)
            }
        }
        return false
    }

    private class LimitedReader(private val stream: InputStream) : Runnable {
        var text: String? = null
            private set

        override fun run() {
            val output = ByteArrayOutputStream()
            val buffer = ByteArray(4096)
            try {
                while (true) {
                    val count = stream.read(buffer)
                    if (count < 0) break
                    if (output.size() + count > MAX_OUTPUT_BYTES) return
                    output.write(buffer, 0, count)
                }
                text = output.toString(Charsets.UTF_8.name())
            } catch (_: java.io.IOException) {
                // An incomplete rule listing cannot establish that cleanup succeeded.
            }
        }
    }
}
