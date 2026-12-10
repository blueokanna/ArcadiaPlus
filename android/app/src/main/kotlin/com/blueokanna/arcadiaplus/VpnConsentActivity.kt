package com.blueokanna.arcadiaplus

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Bundle
import android.widget.Toast

class VpnConsentActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) return
        try {
            val consent = VpnService.prepare(this)
            if (consent == null) connectAndFinish()
            else @Suppress("DEPRECATION") startActivityForResult(consent, 1)
        } catch (_: RuntimeException) {
            Toast.makeText(this, R.string.vpn_start_failed, Toast.LENGTH_SHORT).show()
            finish()
        }
    }

    @Deprecated("Android activity result callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 1 && resultCode == RESULT_OK) connectAndFinish() else finish()
    }

    private fun connectAndFinish() {
        ArcadiaPlusVpnService.quickStart(this)
        finish()
    }
}
