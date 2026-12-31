package com.snowlionworks.thumbctrl

import android.accessibilityservice.AccessibilityService
import android.annotation.SuppressLint
import android.content.Intent
import android.view.accessibility.AccessibilityEvent

/** User-enabled service used only to perform global actions; it observes nothing. */
class KeyService : AccessibilityService() {
    override fun onServiceConnected() {
        instance = this
    }

    override fun onUnbind(intent: Intent?): Boolean {
        instance = null
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        instance = null
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) = Unit

    override fun onInterrupt() = Unit

    companion object {
        // Cleared when the system unbinds the service.
        @SuppressLint("StaticFieldLeak")
        var instance: KeyService? = null
            private set
    }
}
