package io.github.digster.sonic.core.playback

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.AudioProcessor.UnhandledAudioFormatException
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import java.nio.ByteBuffer
import kotlin.math.roundToInt

/**
 * [VoiceBoost] in Media3's chain of audio processors. It is always in the chain,
 * and hands the sound on as it is while voice boost is off, so turning it on
 * needs no new audio track.
 */
@OptIn(UnstableApi::class)
class VoiceBoostProcessor : BaseAudioProcessor() {
    /** Set from the main thread; the sound is processed on the player's. */
    @Volatile var enabled = false

    /** Set when another episode is on its way: its show has a level of its own. */
    @Volatile private var isAnotherEpisode = false

    private var boost: VoiceBoost? = null
    private var format: AudioFormat? = null
    private var frame = FloatArray(0)

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat {
        // Media3 converts everything else to this before it gets here.
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT) throw UnhandledAudioFormatException(inputAudioFormat)
        return inputAudioFormat
    }

    /** The next sound is another episode's, so the gain found for this one means nothing to it. */
    fun startAnotherEpisode() {
        isAnotherEpisode = true
    }

    // The one without the stream's metadata is deprecated, and Media3 calls this one.
    override fun onFlush(streamMetadata: androidx.media3.common.audio.AudioProcessor.StreamMetadata) {
        val current = boost.takeUnless { isAnotherEpisode }
        isAnotherEpisode = false
        if (current != null && format == inputAudioFormat) {
            current.startAfresh()
        } else {
            boost = VoiceBoost(inputAudioFormat.sampleRate, inputAudioFormat.channelCount, current?.gainDb ?: 0.0)
            format = inputAudioFormat
            frame = FloatArray(inputAudioFormat.channelCount)
        }
    }

    override fun onReset() {
        boost = null
        format = null
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        if (!inputBuffer.hasRemaining()) return
        val output = replaceOutputBuffer(inputBuffer.remaining())
        val boost = boost
        boost?.enabled = enabled
        if (boost == null || boost.isIdle) {
            output.put(inputBuffer)
        } else {
            while (inputBuffer.hasRemaining()) {
                for (channel in frame.indices) frame[channel] = inputBuffer.short / FULL_SCALE
                boost.process(frame)
                for (sample in frame) {
                    val value = (sample * FULL_SCALE).roundToInt()
                    output.putShort(value.coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt()).toShort())
                }
            }
        }
        output.flip()
    }

    private companion object {
        const val FULL_SCALE = 32_768f
    }
}

/**
 * The player's renderers, with [voiceBoost] ahead of Media3's own silence skipping
 * and speed: a pause is not turned up (`VoiceBoost`'s gate), so what is boosted is
 * still silent where it was.
 */
@OptIn(UnstableApi::class)
internal class SoundRenderersFactory(
    context: Context,
    private val voiceBoost: VoiceBoostProcessor,
) : DefaultRenderersFactory(context) {
    override fun buildAudioSink(
        context: Context,
        enableFloatOutput: Boolean,
        enableAudioOutputPlaybackParams: Boolean,
    ): AudioSink =
        DefaultAudioSink
            .Builder(context)
            .setEnableFloatOutput(enableFloatOutput)
            .setEnableAudioOutputPlaybackParameters(enableAudioOutputPlaybackParams)
            .setAudioProcessorChain(DefaultAudioSink.DefaultAudioProcessorChain(voiceBoost))
            .build()
}
