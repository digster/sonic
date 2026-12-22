package io.github.digster.sonic.core.playback

import io.github.digster.sonic.core.sync.json.JsonBool
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

/** Every case in fixtures/voice-boost; the Mac makes and measures the same tones. */
class VoiceBoostTest {
    private fun JsonObject.number(name: String) = (this[name] as JsonNumber).double

    private fun tone(
        hz: Double,
        dbfs: Double,
        frame: Int,
        rate: Int,
    ) = sqrt(2.0) * 10.0.pow(dbfs / 20) * sin(2 * PI * hz * frame / rate)

    @Test
    fun `every shared case`() {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val file = StrictJsonParser.parse(File(root, "fixtures/voice-boost/cases.json").readBytes()) as JsonObject
        val cases = file.array("cases")!!.map { it as JsonObject }
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val rate = case.number("sampleRate").toInt()
            val frames = (case.number("seconds") * rate).toInt()
            val tones = case.array("tones")!!.map { it as JsonObject }
            val boost = VoiceBoost(rate, case.number("channels").toInt())
            boost.enabled = (case["enabled"] as JsonBool).value
            val frame = FloatArray(case.number("channels").toInt())
            var energy = 0.0
            var peak = 0f
            for (index in 0 until frames) {
                val sounding = tones.filter { index >= it.number("from") * rate && index < it.number("to") * rate }
                frame.fill(sounding.sumOf { tone(it.number("hz"), it.number("dbfs"), index, rate) }.toFloat())
                boost.process(frame)
                peak = maxOf(peak, frame.maxOf(::abs))
                if (index >= frames - rate) energy += frame.sumOf { (it * it).toDouble() } / frame.size
            }
            assertEquals(case.string("name"), case.number("level"), 10 * log10(energy / rate), case.number("tolerance"))
            if (boost.enabled) assertTrue("${case.string("name")}: peak $peak", peak <= 0.8913f)
        }
    }

    @Test
    fun `turning it on and off makes no step in the sound`() {
        val rate = 44_100
        val boost = VoiceBoost(rate, 1, startingGainDb = 12.0)
        val frame = FloatArray(1)
        var before = 0f
        var largest = 0f
        for (index in 0 until rate) {
            if (index == rate / 4) boost.enabled = true
            if (index == rate / 2) boost.enabled = false
            frame[0] = tone(200.0, -30.0, index, rate).toFloat()
            boost.process(frame)
            if (index > 0) largest = maxOf(largest, abs(frame[0] - before))
            before = frame[0]
        }
        // A 200 Hz tone at -18 dBFS moves by 0.0051 from one sample to the next.
        assertTrue("$largest", largest < 0.006f)
        assertTrue(boost.isIdle)
    }

    @Test
    fun `off, the samples are untouched`() {
        val boost = VoiceBoost(44_100, 2)
        val frame = floatArrayOf(0.123f, -0.9999f)
        boost.process(frame)
        assertArrayEquals(floatArrayOf(0.123f, -0.9999f), frame, 0f)
    }

    @Test
    fun `after a seek the gain is as it was`() {
        val boost = VoiceBoost(8_000, 1)
        boost.enabled = true
        val frame = FloatArray(1)
        repeat(8_000 * 6) {
            frame[0] = tone(500.0, -30.0, it, 8_000).toFloat()
            boost.process(frame)
        }
        val gain = boost.gainDb
        assertTrue(gain > 10)
        boost.startAfresh()
        assertEquals(gain, boost.gainDb, 0.0)
    }
}
