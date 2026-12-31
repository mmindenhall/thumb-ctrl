package com.snowlionworks.thumbctrl

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import kotlin.math.PI
import kotlin.math.min
import kotlin.math.sin

/** Short beep mixed over other audio (no audio focus is requested), and optional vibration. */
class Feedback(context: Context) {
    @Suppress("DEPRECATION")
    private val vibrator = context.getSystemService(Context.VIBRATOR_SERVICE) as Vibrator

    private val tone: AudioTrack by lazy {
        val samples = ShortArray(RATE * TONE_MS / 1000)
        val fade = RATE / 200
        for (i in samples.indices) {
            val envelope = min(1.0, min(i, samples.lastIndex - i).toDouble() / fade)
            samples[i] = (sin(2 * PI * FREQUENCY * i / RATE) * envelope * Short.MAX_VALUE * 0.8).toInt().toShort()
        }
        AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build(),
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(RATE)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build(),
            )
            .setTransferMode(AudioTrack.MODE_STATIC)
            .setBufferSizeInBytes(samples.size * Short.SIZE_BYTES)
            .build()
            .also { it.write(samples, 0, samples.size) }
    }

    fun play(volume: Float, vibrate: Boolean) {
        if (volume > 0f) {
            tone.stop()
            tone.reloadStaticData()
            tone.setVolume(volume)
            tone.play()
        }
        if (vibrate && vibrator.hasVibrator()) vibrate()
    }

    @Suppress("DEPRECATION")
    private fun vibrate() {
        // Notification usage, because Android drops touch vibrations from background apps.
        val attributes = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION).build()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            vibrator.vibrate(VibrationEffect.createOneShot(VIBRATION_MS, VibrationEffect.DEFAULT_AMPLITUDE), attributes)
        } else {
            vibrator.vibrate(VIBRATION_MS, attributes)
        }
    }

    private companion object {
        const val RATE = 44_100
        const val FREQUENCY = 880
        const val TONE_MS = 80
        const val VIBRATION_MS = 60L
    }
}
