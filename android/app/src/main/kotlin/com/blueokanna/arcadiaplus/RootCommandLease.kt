package com.blueokanna.arcadiaplus

import android.net.LocalServerSocket
import android.os.Process
import android.os.SystemClock
import android.util.Log
import androidx.annotation.Keep
import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** All live firewall changes finish on the root side before it handles EOF. */
internal class RootCommandLease private constructor(process: java.lang.Process) {
    private val input = DataInputStream(process.inputStream)
    private val output = DataOutputStream(process.outputStream)
    private val reader = Executors.newSingleThreadExecutor { task ->
        Thread(task, "arcadiaplus-root-lease").apply { isDaemon = true }
    }
    var connected = true
        private set

    fun execute(command: String) = exchange(command)

    fun disarm() {
        if (connected) exchange("done")
        disconnect()
    }

    private fun exchange(command: String?): String? = try {
        if (command != null) {
            output.writeUTF(command)
            output.flush()
        }
        reader.submit<String?> {
            when (val size = input.readInt()) {
                -1 -> null
                in 0..RootBackend.MAX_OUTPUT_BYTES -> ByteArray(size).also(input::readFully).toString(Charsets.UTF_8)
                else -> throw IOException("Invalid root response size")
            }
        }.get(10, TimeUnit.SECONDS)
    } catch (error: InterruptedException) {
        disconnect()
        Thread.currentThread().interrupt()
        null
    } catch (error: Exception) {
        disconnect()
        Log.w("ArcadiaPlusRoot", "Root firewall connection ended", error)
        null
    }

    private fun disconnect() {
        connected = false
        try { output.close() } catch (_: IOException) {}
        reader.shutdownNow()
    }

    companion object {
        fun open(su: String, entry: String, uid: Int, journal: String): RootCommandLease? {
            val process = try {
                ProcessBuilder(su, "-c", "$entry $uid $journal 2>/dev/null").start()
            } catch (_: IOException) {
                return null
            }
            val lease = RootCommandLease(process)
            if (lease.exchange(null) == "ready") return lease
            lease.disconnect()
            return null
        }
    }
}

/** The root process retains its authorization through app death and cleans only this UID's rules. */
@Keep
internal object RootLeaseMain {
    @JvmStatic
    fun main(args: Array<String>) {
        if (Process.myUid() != 0 || args.size != 2) return
        val uid = args[0].toIntOrNull()?.takeIf { it > 0 } ?: return
        val journal = args[1]
        val binary = journal.removeSuffix(":dns").removeSuffix(":bpf")
        if (binary !in RootBackend.IPTABLES_PATHS) return
        val classifier = RootBackend.appProcess(System.getenv("CLASSPATH"), "ClassifierLoader") ?: return
        val v6 = binary.removeSuffix("iptables") + "ip6tables"
        fun execute(command: String): String? {
            if (command != "id -u" && command != "$classifier load $uid" && command != "$classifier remove $uid" &&
                !command.startsWith("$binary -t nat ") && !command.startsWith("$binary -t filter ") &&
                !command.startsWith("$v6 -t filter ")) return null
            if (!command.split(' ').all(RootBackend.safeToken::matches)) return null
            return RootBackend.runCommand(ProcessBuilder("/system/bin/sh", "-c", command))
        }

        val input = DataInputStream(System.`in`)
        val output = DataOutputStream(System.out)
        fun reply(result: String?) {
            val bytes = result?.toByteArray(Charsets.UTF_8)
            output.writeInt(bytes?.size ?: -1)
            if (bytes != null) output.write(bytes)
            output.flush()
        }

        // A rapid relaunch must wait until the previous process has removed its rules.
        val socket = acquire(uid) ?: return
        try {
            var armed = true
            try {
                reply("ready")
                while (true) {
                    val command = input.readUTF()
                    if (command == "done") {
                        armed = false
                        reply("")
                        return
                    }
                    reply(execute(command))
                }
            } catch (_: IOException) {
                // Closing the app's pipe is the release signal even after a forced exit.
            } finally {
                if (armed) {
                    val cleanup = RootSession(
                        uid = uid,
                        findSu = { "root" },
                        binaries = { listOf(binary) },
                        execute = { _, command -> execute(command) },
                        acquireForeground = { false },
                        releaseForeground = {},
                        startListener = { -1 },
                        stopListener = { true },
                        savePendingBinary = { true },
                        pendingBinary = journal,
                        classifier = classifier,
                    )
                    repeat(3) {
                        cleanup.stop()
                        if (!cleanup.hasResources()) return
                        SystemClock.sleep(100)
                    }
                    Log.e("ArcadiaPlusRoot", "Root firewall cleanup is pending for UID $uid")
                }
            }
        } finally {
            // LocalServerSocket.close() predates its API 28 Closeable interface.
            try {
                socket.close()
            } catch (error: IOException) {
                Log.w("ArcadiaPlusRoot", "Cannot close the root firewall lock", error)
            }
        }
    }

    private fun acquire(uid: Int): LocalServerSocket? {
        val deadline = SystemClock.elapsedRealtime() + 8_000
        do {
            try {
                return LocalServerSocket("arcadiaplus.root.$uid")
            } catch (_: IOException) {
                SystemClock.sleep(50)
            }
        } while (SystemClock.elapsedRealtime() < deadline)
        return null
    }
}
