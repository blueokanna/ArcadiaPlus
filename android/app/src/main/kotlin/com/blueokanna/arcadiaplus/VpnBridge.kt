package com.blueokanna.arcadiaplus

import java.util.concurrent.atomic.AtomicLong

/** Android may recycle an fd before the Flutter caller confirms startup. */
internal class VpnStart(val fd: Int) {
    private companion object { val ids = AtomicLong() }
    val session = ids.incrementAndGet()
    fun matches(descriptor: Int, id: Long) = fd == descriptor && session == id
}

/** Only VPN workers may enter open/close. Teardown joins the packet loop and
 * may outlive Android's onDestroy callback. A successor must wait for that
 * join, but the main thread and status readers must never wait for it. */
internal class VpnBridge {
    @Volatile private var owner: Any? = null
    @Volatile private var teardown: (() -> Unit)? = null
    @Volatile private var shutdown: (() -> Unit)? = null
    val cleanupPending: Boolean get() = owner == null && (teardown != null || shutdown != null)

    fun ready(token: Any?): Boolean = token != null && owner === token

    @Synchronized fun open(
        token: Any,
        current: () -> Boolean,
        initialize: () -> Boolean,
        clear: () -> Unit,
    ): Boolean {
        if (!current()) return false
        if (ready(token)) return true
        // A replacement may already have configured its proxy. Join the old
        // packet worker, but never replay an old proxy stop against it.
        shutdown = null
        release()
        if (!current()) return false
        teardown = clear
        try {
            if (!initialize() || !current()) return false
            owner = token
            return true
        } finally {
            if (!ready(token)) release()
        }
    }

    @Synchronized fun close(token: Any, afterClear: (() -> Unit)? = null) {
        if (!ready(token)) return
        shutdown = afterClear
        release()
    }

    @Synchronized fun runIfOwner(token: Any, action: () -> Boolean): Boolean =
        ready(token) && action()

    @Synchronized fun retryCleanup(
        current: () -> Boolean = { true },
        stopIfIdle: (() -> Unit)? = null,
    ): Boolean {
        if (owner != null || !current()) return false
        if (shutdown == null) shutdown = stopIfIdle
        release()
        return current()
    }

    private fun release() {
        owner = null
        // Keep the callback for the next open if native cleanup throws.
        teardown?.invoke()
        teardown = null
        // If only the proxy failed, the descriptor has already been closed.
        // Retrying must not touch a potentially recycled descriptor.
        shutdown?.invoke()
        shutdown = null
    }
}
