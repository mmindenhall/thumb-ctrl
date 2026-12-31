package com.snowlionworks.thumbctrl

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.concurrent.Executors

/** Reads document grants immediately: providers such as Drive may expose only an opaque URI. */
class ProfileFiles(private val context: Context, private val channel: MethodChannel) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var picker: MethodChannel.Result? = null

    fun pick(activity: MainActivity?, result: MethodChannel.Result) {
        if (activity == null || picker != null) {
            result.error("picker", "Open Thumb Ctrl and finish any other file selection first.", null)
            return
        }
        // Cloud providers disagree on the MIME type for a custom suffix.
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
        }
        activity.startActivityForResult(intent, REQUEST)
        picker = result
    }

    fun selected(resultCode: Int, data: Intent?) {
        val result = picker ?: return
        picker = null
        if (resultCode != Activity.RESULT_OK) {
            result.success(null)
            return
        }
        read(data?.data) { bytes, error ->
            if (error != null) result.error("profile", error, null) else result.success(bytes)
        }
    }

    fun open(intent: Intent) {
        val uri = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> {
                if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                }
            }
            else -> return
        }
        read(uri) { bytes, error ->
            if (error != null) channel.invokeMethod("error", mapOf("message" to error))
            else channel.invokeMethod("openProfile", mapOf("bytes" to bytes))
        }
    }

    private fun read(uri: Uri?, done: (ByteArray?, String?) -> Unit) {
        if (uri == null || uri.scheme != "content") {
            done(null, "Choose a .thumbctrl file from Files or Drive.")
            return
        }
        worker.execute {
            try {
                val buffer = ByteArray(64 * 1024 + 1)
                var size = 0
                val stream = context.contentResolver.openInputStream(uri) ?: throw IOException("File unavailable")
                stream.use {
                    while (size < buffer.size) {
                        val count = it.read(buffer, size, buffer.size - size)
                        if (count < 0) break
                        size += count
                    }
                }
                if (size == buffer.size) throw IOException("Profile exceeds 64 KiB")
                val bytes = buffer.copyOf(size)
                main.post { done(bytes, null) }
            } catch (e: IOException) {
                main.post { done(null, "Cannot read profile: ${e.message}") }
            } catch (_: SecurityException) {
                main.post { done(null, "No access to this file. Use Manage → Import profile to select it again.") }
            } catch (_: IllegalArgumentException) {
                main.post { done(null, "The file provider could not open this document.") }
            }
        }
    }

    companion object {
        const val REQUEST = 3401
    }
}
