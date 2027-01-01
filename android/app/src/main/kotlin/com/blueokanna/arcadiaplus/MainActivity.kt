package com.blueokanna.arcadiaplus

import android.Manifest
import android.app.Activity
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.net.toUri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    companion object {
        private const val TAG = "ArcadiaPlusMainActivity"
        private const val VPN_REQUEST_CODE = 1001
        private const val NOTIFICATION_PERMISSION_CODE = 1002
        private const val IMAGE_REQUEST_CODE = 1003
    }

    private var pendingConsent: ((Boolean) -> Unit)? = null
    private class ImageRequest(val result: MethodChannel.Result, val scanQr: Boolean)
    private var pendingImage: ImageRequest? = null

    internal fun pickImage(result: MethodChannel.Result, scanQr: Boolean) {
        if (pendingImage != null || isFinishing || isDestroyed) {
            result.error("busy", "Image picker is unavailable", null)
            return
        }
        pendingImage = ImageRequest(result, scanQr)
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "image/*"
            }
            @Suppress("DEPRECATION") startActivityForResult(intent, IMAGE_REQUEST_CODE)
        } catch (_: RuntimeException) {
            pendingImage = null
            result.error("picker", "Cannot open the image picker", null)
        }
    }

    internal fun onUsageAcknowledged(requestNotifications: Boolean) {
        RuleUpdateJob.schedule(this)
        if (requestNotifications) requestNotificationPermission()
    }

    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) !=
                            PackageManager.PERMISSION_GRANTED
            ) {
                ActivityCompat.requestPermissions(
                        this,
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        NOTIFICATION_PERMISSION_CODE
                )
            }
        }
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine = AndroidRuntime.attach(this)
    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onTrimMemory(level: Int) {
        if (level != ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN) {
            super.onTrimMemory(level)
            return
        }
        // The embedding also sends UI_HIDDEN as a generic Dart pressure warning,
        // which may arrive before the lifecycle change when a picker opens.
        // Keep the engine trims. The hidden lifecycle event clears the image cache.
        if (isDestroyed) return
        val engine = flutterEngine ?: return
        engine.dartExecutor.notifyLowMemoryWarning()
        engine.renderer.onTrimMemory(level)
        engine.platformViewsController.onTrimMemory(level)
    }

    internal fun handleUiCall(call: MethodCall, result: MethodChannel.Result) {
            when (call.method) {
                "requestQuickSettingsTile" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        getSystemService(android.app.StatusBarManager::class.java)
                            .requestAddTileService(
                                android.content.ComponentName(this, ArcadiaPlusTileService::class.java),
                                 "ArcadiaPlus", android.graphics.drawable.Icon.createWithResource(this, R.drawable.ic_stat_arcadia),
                                mainExecutor,
                            ) { code -> result.success(code) }
                    } else {
                        result.success(-1)
                    }
                }
                "getDeviceInfo" -> {
                    result.success(getDeviceInfo())
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_PATH", "APK path is required", null)
                    } else {
                        installApk(path, result)
                    }
                }
                else -> {
                    result.notImplemented()
                }
            }
    }

    private fun installApk(path: String, result: MethodChannel.Result) {
        val apk = File(path)
        if (!apk.isFile || !apk.canRead()) {
            result.error("APK_NOT_FOUND", "Downloaded APK is not readable", null)
            return
        }

        preflightInstall(apk)?.let {
            result.success(it)
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        !packageManager.canRequestPackageInstalls()
        ) {
            startActivity(
                    Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                        data = "package:$packageName".toUri()
                    }
            )
            result.success(mapOf("launched" to false, "requiresPermission" to true))
            return
        }

        try {
            val uri =
                    FileProvider.getUriForFile(
                            this,
                            "$packageName.fileprovider",
                            apk,
                    )
            startActivity(
                    Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
            )
            result.success(mapOf("launched" to true))
        } catch (error: Exception) {
            Log.e(TAG, "Failed to launch APK installer", error)
            result.error("INSTALL_FAILED", error.message, null)
        }
    }

    /// Everything that decides whether a downloaded APK can replace the
    /// installed app, checked before the system installer is involved.
    private fun preflightInstall(apk: File): Map<String, Any>? {
        val archive =
                try {
                    packageManager.getPackageArchiveInfo(apk.absolutePath, packageInfoFlags())
                } catch (error: Exception) {
                    Log.e(TAG, "Failed to read the downloaded APK", error)
                    null
                } ?: return mapOf("launched" to false, "error" to "apk_unreadable")

        val installed =
                try {
                    packageManager.getPackageInfo(packageName, packageInfoFlags())
                } catch (error: Exception) {
                    Log.w(TAG, "Failed to read the installed package", error)
                    return null
                }

        val archiveCode = versionCodeOf(archive)
        val installedCode = versionCodeOf(installed)
        if (archiveCode <= installedCode) {
            return mapOf(
                    "launched" to false,
                    "error" to "version_not_newer",
                    "apkVersionCode" to archiveCode,
                    "installedVersionCode" to installedCode,
                    "apkVersionName" to (archive.versionName ?: ""),
            )
        }

        val archiveSigner = signerDigest(archive)
        val installedSigner = signerDigest(installed)
        if (archiveSigner != null && installedSigner != null && archiveSigner != installedSigner) {
            return mapOf("launched" to false, "error" to "signature_mismatch")
        }
        return null
    }

    @Suppress("DEPRECATION")
    private fun packageInfoFlags(): Int =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                PackageManager.GET_SIGNING_CERTIFICATES
            } else {
                PackageManager.GET_SIGNATURES
            }

    @Suppress("DEPRECATION")
    private fun versionCodeOf(info: PackageInfo): Long =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.longVersionCode
            } else {
                info.versionCode.toLong()
            }

    /// SHA-256 of the certificate that currently signs [info], read the same
    /// way for an APK archive and for an installed package.
    ///
    /// Under key rotation the history carries the past signers as well; the
    /// last entry is the current one, and that is the one an update has to
    /// match. A signing record that cannot be read returns null and the
    /// comparison is skipped — the installer stays the authority in that case,
    /// rather than this check inventing a mismatch it cannot prove.
    @Suppress("DEPRECATION")
    private fun signerDigest(info: PackageInfo): String? {
        val signature =
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    val signing = info.signingInfo ?: return null
                    val signatures =
                            if (signing.hasMultipleSigners()) {
                                signing.apkContentsSigners
                            } else {
                                signing.signingCertificateHistory
                            }
                    signatures.lastOrNull() ?: return null
                } else {
                    info.signatures?.lastOrNull() ?: return null
                }
        val digest = MessageDigest.getInstance("SHA-256")
        return digest.digest(signature.toByteArray()).joinToString("") { "%02x".format(it) }
    }

    internal fun requestVpnConsent(intent: Intent, complete: (Boolean) -> Unit) {
        check(pendingConsent == null && !isFinishing && !isDestroyed) { "VPN consent unavailable" }
        pendingConsent = complete
        try {
            @Suppress("DEPRECATION") startActivityForResult(intent, VPN_REQUEST_CODE)
        } catch (error: RuntimeException) {
            pendingConsent = null
            throw error
        }
    }

    private fun finishVpnConsent(granted: Boolean) {
        val complete = pendingConsent ?: return
        pendingConsent = null
        complete(granted)
    }

    private fun getDeviceInfo(): Map<String, Any> {
        return mapOf(
                "brand" to Build.BRAND,
                "model" to Build.MODEL,
                "manufacturer" to Build.MANUFACTURER,
                "device" to Build.DEVICE,
                "product" to Build.PRODUCT,
                "sdkVersion" to Build.VERSION.SDK_INT,
                "release" to Build.VERSION.RELEASE,
                "display" to Build.DISPLAY,
                "hardware" to Build.HARDWARE,
                "windowAccelerated" to window.decorView.isHardwareAccelerated
        )
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)

        if (requestCode == VPN_REQUEST_CODE) finishVpnConsent(resultCode == Activity.RESULT_OK)
        if (requestCode == IMAGE_REQUEST_CODE) {
            val request = pendingImage ?: return
            pendingImage = null
            val uri = data?.data?.takeIf { resultCode == Activity.RESULT_OK }
            if (uri == null) request.result.success(null)
            else AndroidRuntime.readImage(applicationContext, uri, request.scanQr, request.result)
        }
    }

    override fun onResume() {
        super.onResume()
        AndroidRuntime.publishVpnState()
    }

    override fun onDestroy() {
        finishVpnConsent(false)
        pendingImage?.result?.success(null)
        pendingImage = null
        AndroidRuntime.detach(this)
        super.onDestroy()
    }
}
