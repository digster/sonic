package io.github.digster.sonic.core.playback

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.AudioProcessor.StreamMetadata
import androidx.media3.common.util.UnstableApi
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin

/** Voice boost as Media3 feeds it: 16-bit samples, in buffers of any size. */
@OptIn(UnstableApi::class)
class VoiceBoostProcessorTest {
    private fun processor(enabled: Boolean) =
        VoiceBoostProcessor().apply {
            this.enabled = enabled
            configure(AudioFormat(44_100, 2, C.ENCODING_PCM_16BIT))
            flush(StreamMetadata.DEFAULT)
        }

    /** Five seconds of a quiet tone, two channels. */
    private val quiet =
        ShortArray(44_100 * 5 * 2) { (500 * sin(2 * PI * 440 * (it / 2) / 44_100)).toInt().toShort() }

    private fun VoiceBoostProcessor.run(
        samples: ShortArray,
        framesAtOnce: Int,
    ): ShortArray {
        val out = ArrayList<Short>(samples.size)
        for (start in samples.indices step framesAtOnce * 2) {
            val some = samples.copyOfRange(start, minOf(start + framesAtOnce * 2, samples.size))
            val input = ByteBuffer.allocateDirect(some.size * 2).order(ByteOrder.nativeOrder())
            some.forEach(input::putShort)
            input.flip()
            queueInput(input)
            assertEquals(0, input.remaining())
            val output = output.order(ByteOrder.nativeOrder())
            while (output.hasRemaining()) out += output.short
        }
        return out.toShortArray()
    }

    @Test
    fun `off, the sound goes through as it is`() {
        assertArrayEquals(quiet, processor(enabled = false).run(quiet, 1_000))
    }

    @Test
    fun `on, a quiet voice is louder, however the sound is cut`() {
        val whole = processor(enabled = true).run(quiet, quiet.size)
        assertArrayEquals(whole, processor(enabled = true).run(quiet, 777))
        val loudest = whole.takeLast(4_000).maxOf { abs(it.toInt()) }
        assertTrue("$loudest", loudest > 1_500)
    }

    @Test
    fun `it can be turned on while it plays`() {
        val processor = processor(enabled = false)
        processor.run(quiet, 1_000)
        processor.enabled = true
        assertTrue(processor.run(quiet, 1_000).takeLast(4_000).maxOf { abs(it.toInt()) } > 1_500)
    }

    @Test
    fun `a seek keeps the gain, another episode starts without one`() {
        fun loudest(prepare: VoiceBoostProcessor.() -> Unit): Int {
            val processor = processor(enabled = true)
            processor.run(quiet, 1_000)
            processor.prepare()
            processor.flush(StreamMetadata.DEFAULT)
            // The first tenth of a second, in which the gain has no time to move.
            return processor.run(quiet.copyOf(8_820), 1_000).maxOf { abs(it.toInt()) }
        }
        assertTrue(loudest {} > 1_500)
        assertTrue(loudest { startAnotherEpisode() } < 700)
    }
}
