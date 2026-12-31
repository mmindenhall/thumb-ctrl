package com.snowlionworks.thumbctrl

import android.accessibilityservice.AccessibilityService
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import android.view.KeyEvent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Process-wide owner of the Flutter engine and native services, so that Dart keeps handling
 * controller events while no activity is attached. Main thread only.
 */
class Core private constructor(private val context: Context) {
    val engine = FlutterEngine(context)
    private val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "thumbctrl/native")
    val profiles = ProfileFiles(context, channel)
    private val audio = context.getSystemService(AudioManager::class.java)
    private val feedback = Feedback(context)
    val ble = Ble(context) { method, arguments -> channel.invokeMethod(method, arguments) }
    var activity: MainActivity? = null

    init {
        channel.setMethodCallHandler(::handle)
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        ble.start()
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "status" -> {
                    val service = KeyService.instance
                    val available = if (service != null && Build.VERSION.SDK_INT >= 30) {
                        val ids = service.systemActions.map { it.id }.toSet()
                        accessibilityActions.filterValues { it in ids }
                    } else accessibilityActions
                    result.success(
                        mapOf(
                            "bluetooth" to ble.status(),
                            "authorized" to (KeyService.instance != null),
                            "actions" to available.keys.toList(),
                            "api" to Build.VERSION.SDK_INT,
                            "chromebook" to chromebook,
                            "paused" to ble.paused,
                        ),
                    )
                    // Dart may have started after the links were established.
                    ble.replay()
                    return
                }
                "pickProfile" -> return profiles.pick(activity, result)
                "permissions" -> {
                    val host = activity ?: return result.error("no_activity", "Open Thumb Ctrl to grant permissions", null)
                    host.requestBluetooth(result)
                    return
                }
                "accessibility" -> context.startActivity(
                    Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                )
                "scan" -> ble.scan()
                "stopScan" -> ble.stopScan()
                "pause" -> ble.paused = call.required("paused")
                "sync" -> ble.syncing = call.required("enabled")
                "connect" -> ble.connect(call.required("id"))
                "disconnect" -> ble.forget(call.required("id"))
                "send" -> send(call.required("action"))
                "feedback" -> feedback.play(
                    call.required<Number>("volume").toFloat().coerceIn(0f, 1f),
                    call.required("vibrate"),
                )
                else -> return result.notImplemented()
            }
            result.success(null)
        } catch (e: Exception) {
            result.error("native", e.message ?: e.javaClass.simpleName, null)
        }
    }

    private val chromebook
        get() = context.packageManager.hasSystemFeature("org.chromium.arc") ||
            context.packageManager.hasSystemFeature("org.chromium.arc.device_management")

    private fun <T> MethodCall.required(name: String): T =
        requireNotNull(argument<T>(name)) { "$method requires '$name'" }

    private fun send(action: String) {
        mediaKeys[action]?.let { key ->
            val now = SystemClock.uptimeMillis()
            audio.dispatchMediaKeyEvent(KeyEvent(now, now, KeyEvent.ACTION_DOWN, key, 0))
            audio.dispatchMediaKeyEvent(KeyEvent(now, SystemClock.uptimeMillis(), KeyEvent.ACTION_UP, key, 0))
            return
        }
        volumeSteps[action]?.let { direction ->
            audio.adjustStreamVolume(AudioManager.STREAM_MUSIC, direction, AudioManager.FLAG_SHOW_UI)
            return
        }
        val global = requireNotNull(accessibilityActions[action]) { "Unsupported action on this device: $action" }
        val service = checkNotNull(KeyService.instance) { "Turn on the Thumb Ctrl accessibility service" }
        check(service.performGlobalAction(global)) { "Android rejected the action: $action" }
    }

    companion object {
        private val mediaKeys = mapOf(
            "playPause" to KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            "stop" to KeyEvent.KEYCODE_MEDIA_STOP,
            "previous" to KeyEvent.KEYCODE_MEDIA_PREVIOUS,
            "next" to KeyEvent.KEYCODE_MEDIA_NEXT,
        )

        private val volumeSteps = mapOf(
            "volumeUp" to AudioManager.ADJUST_RAISE,
            "volumeDown" to AudioManager.ADJUST_LOWER,
        )

        private val accessibilityActions: Map<String, Int> = buildMap {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                put("left", AccessibilityService.GLOBAL_ACTION_DPAD_LEFT)
                put("right", AccessibilityService.GLOBAL_ACTION_DPAD_RIGHT)
                put("up", AccessibilityService.GLOBAL_ACTION_DPAD_UP)
                put("down", AccessibilityService.GLOBAL_ACTION_DPAD_DOWN)
                put("select", AccessibilityService.GLOBAL_ACTION_DPAD_CENTER)
            }
            put("back", AccessibilityService.GLOBAL_ACTION_BACK)
            put("home", AccessibilityService.GLOBAL_ACTION_HOME)
            put("recents", AccessibilityService.GLOBAL_ACTION_RECENTS)
        }

        // Holds only the application context.
        @SuppressLint("StaticFieldLeak")
        private var instance: Core? = null

        fun get(context: Context): Core = instance ?: Core(context.applicationContext).also { instance = it }
    }
}
