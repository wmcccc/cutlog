package com.cutlog.app

import android.content.Context
import android.media.AudioManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** 整條播放時向系統要聲音焦點，讓別的 app 的音樂暫停（Dart 端在 `audio_focus.dart`）。 */
@Suppress("DEPRECATION") // 舊寫法每個 Android 版本都能用
class AudioFocus(context: Context, private val channel: MethodChannel) :
    MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "cutlog/audio_focus"
    }

    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    // 只是被壓低音量（通知聲）不用停
    private val listener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change == AudioManager.AUDIOFOCUS_LOSS ||
            change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT
        ) {
            channel.invokeMethod("lost", null)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "request" -> result.success(
                audio.requestAudioFocus(
                    listener,
                    AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN,
                ) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
            )
            "release" -> {
                audio.abandonAudioFocus(listener)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }
}
