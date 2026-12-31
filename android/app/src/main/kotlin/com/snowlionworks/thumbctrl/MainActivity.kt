package com.snowlionworks.thumbctrl

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.content.pm.PackageManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** A view onto the process-wide engine owned by [Core], which outlives this activity. */
class MainActivity : FlutterActivity() {
    private var permissionResult: MethodChannel.Result? = null

    override fun provideFlutterEngine(context: Context): FlutterEngine = Core.get(context).engine

    override fun shouldDestroyEngineWithHost() = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            Core.get(this).profiles.open(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        Core.get(this).profiles.open(intent)
    }

    @Deprecated("Flutter plugins also receive activity results through this callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == ProfileFiles.REQUEST) {
            Core.get(this).profiles.selected(resultCode, data)
        } else {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onStart() {
        super.onStart()
        Core.get(this).activity = this
    }

    override fun onResume() {
        super.onResume()
        // Permissions may have changed in system settings.
        Core.get(this).ble.refresh()
    }

    override fun onDestroy() {
        permissionResult?.error("cancelled", "The app window closed during the permission request", null)
        permissionResult = null
        val core = Core.get(this)
        if (core.activity === this) core.activity = null
        super.onDestroy()
    }

    fun requestBluetooth(result: MethodChannel.Result) {
        if (permissionResult != null) {
            result.error("busy", "A permission request is already open", null)
            return
        }
        permissionResult = result
        requestPermissions(Ble.requestedPermissions(), PERMISSION_REQUEST)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != PERMISSION_REQUEST) return
        val result = permissionResult ?: return
        permissionResult = null
        val ble = Core.get(this).ble
        // Only the Bluetooth grants matter; a denied notification permission is not a failure.
        if (Ble.requiredPermissions().all { checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }) {
            ble.refresh()
            result.success(null)
        } else {
            result.error("denied", "Bluetooth permission was denied. Allow it in the app's system settings.", null)
        }
    }

    private companion object {
        const val PERMISSION_REQUEST = 1
    }
}
