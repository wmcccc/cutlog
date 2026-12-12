package io.flutter.plugins.videoplayer

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.Collections
import java.util.WeakHashMap

// cutlog 加的檔案：音量放大到 200%。改了哪些見 CUTLOG_CHANGES.md。

/** 每個樣本乘倍數、超過滿格就削掉（跟 FFmpeg 的 volume 同算法）。倍數約 20 ms 漸變，不會「啪」。 */
@OptIn(UnstableApi::class)
class GainProcessor : BaseAudioProcessor() {
  @Volatile var targetGain = 1f
  private var currentGain = 1f
  private var channels = 2
  private var rate = 48000

  override fun onConfigure(
      inputAudioFormat: AudioProcessor.AudioFormat
  ): AudioProcessor.AudioFormat {
    if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT) {
      throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
    }
    channels = inputAudioFormat.channelCount
    rate = inputAudioFormat.sampleRate
    return inputAudioFormat
  }

  // seek 之後直接用目標倍數，不從舊的漸變過去
  override fun onFlush() {
    currentGain = targetGain
  }

  override fun queueInput(inputBuffer: ByteBuffer) {
    val frames = inputBuffer.remaining() / (2 * channels)
    val out = replaceOutputBuffer(frames * 2 * channels).order(ByteOrder.nativeOrder())
    val input = inputBuffer.order(ByteOrder.nativeOrder())
    val target = targetGain
    val slew = 1f / (rate * 0.02f)
    repeat(frames) {
      val d = target - currentGain
      currentGain += if (d > slew) slew else if (d < -slew) -slew else d
      repeat(channels) {
        val v = Math.round(input.getShort() * currentGain)
        out.putShort(v.coerceIn(-32768, 32767).toShort())
      }
    }
    inputBuffer.position(inputBuffer.limit())
    out.flip()
  }
}

@OptIn(UnstableApi::class)
object CutlogGain {
  private val byExo: MutableMap<ExoPlayer, GainProcessor> =
      Collections.synchronizedMap(WeakHashMap())

  /** Dart 端用 setVolume(10 + 倍數) 設放大倍數；0～1 是一般音量。 */
  const val GAIN_OFFSET = 10.0

  fun renderersFactory(context: Context, processor: GainProcessor) =
      object : DefaultRenderersFactory(context) {
        override fun buildAudioSink(
            context: Context,
            enableFloatOutput: Boolean,
            enableAudioTrackPlaybackParams: Boolean
        ): AudioSink =
            DefaultAudioSink.Builder(context)
                .setAudioProcessors(arrayOf<AudioProcessor>(processor))
                .setEnableFloatOutput(false)
                .setEnableAudioTrackPlaybackParams(enableAudioTrackPlaybackParams)
                .build()
      }

  fun register(exo: ExoPlayer, processor: GainProcessor) {
    byExo[exo] = processor
  }

  fun setGain(exo: ExoPlayer, gain: Double) {
    byExo[exo]?.targetGain = gain.coerceIn(1.0, 2.0).toFloat()
  }
}
