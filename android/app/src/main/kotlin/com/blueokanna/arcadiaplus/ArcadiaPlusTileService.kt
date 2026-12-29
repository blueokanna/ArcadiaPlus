package com.blueokanna.arcadiaplus

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Intent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.IntentFilter
import android.graphics.drawable.Icon
import android.net.VpnService
import androidx.core.content.ContextCompat
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class ArcadiaPlusTileService : TileService() {
    companion object {
        const val ACTION_STATE_CHANGED = "com.blueokanna.arcadiaplus.VPN_STATE_CHANGED"
    }

    private val scope = MainScope()
    private var listening = false
    private val stateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) { updateTile() }
    }

    override fun onCreate() {
        super.onCreate()
        if (RootBackend.hasResources() == null) scope.launch {
            try {
                withContext(Dispatchers.IO) { RootBackend.session(applicationContext) }
            } catch (error: IllegalStateException) {
                Log.w("ArcadiaPlusTile", "Cannot read root cleanup state", error)
                return@launch
            }
            if (listening) updateTile()
        }
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    override fun onStartListening() {
        super.onStartListening()
        if (!listening) {
            ContextCompat.registerReceiver(this, stateReceiver,
                IntentFilter(ACTION_STATE_CHANGED), ContextCompat.RECEIVER_NOT_EXPORTED)
            listening = true
        }
        updateTile()
    }
    
    override fun onStopListening() {
        if (listening) {
            unregisterReceiver(stateReceiver)
            listening = false
        }
        super.onStopListening()
    }

    override fun onClick() {
        super.onClick()
        
        if (RootBackend.hasResources() != false || ArcadiaPlusVpnService.transitioning) return
        if (ArcadiaPlusVpnService.connected) {
            ArcadiaPlusVpnService.quickStop()
        } else if (AndroidRuntime.hasOtherVpn(this)) {
            return
        } else if (!AndroidRuntime.usageAcknowledged(this)) {
            openActivity(MainActivity::class.java)
        } else if (VpnService.prepare(this) == null) {
            ArcadiaPlusVpnService.quickStart(this)
        } else {
            openActivity(VpnConsentActivity::class.java)
        }
        
        updateTile()
    }

    private fun openActivity(activity: Class<*>) {
        val intent = Intent(this, activity).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pending = PendingIntent.getActivity(
                this, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            startActivityAndCollapse(pending)
        } else {
            startActivityAndCollapseCompat(intent)
        }
    }

    @SuppressLint("StartActivityAndCollapseDeprecated")
    @Suppress("DEPRECATION")
    private fun startActivityAndCollapseCompat(intent: Intent) {
        startActivityAndCollapse(intent)
    }
    
    private fun updateTile() {
        val tile = qsTile ?: return
        
        val rootSession = RootBackend.hasResources()
        val connecting = rootSession == null || ArcadiaPlusVpnService.transitioning
        val connected = ArcadiaPlusVpnService.connected
        tile.icon = Icon.createWithResource(this, R.drawable.ic_stat_arcadia)
        tile.state = when {
            rootSession == true || connecting -> Tile.STATE_UNAVAILABLE
            connected -> Tile.STATE_ACTIVE
            else -> Tile.STATE_INACTIVE
        }
        val status = getString(when {
            rootSession == true -> R.string.vpn_root_session
            connecting -> R.string.vpn_changing
            connected -> R.string.vpn_connected
            else -> R.string.vpn_disconnected
        })
        tile.label = "ArcadiaPlus"
        tile.contentDescription = "ArcadiaPlus · $status"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) tile.subtitle = status
        
        tile.updateTile()
    }
}
