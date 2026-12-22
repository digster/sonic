package io.github.digster.sonic.core.playback

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.log10
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * Brings speech to one level: takes out rumble, lifts consonants a little, evens
 * out quiet and loud, and never passes -1 dBFS. The chain and its cases are
 * shared with the Mac (fixtures/voice-boost); the names below are the README's.
 *
 * Not safe for several threads, but for [enabled], which any may set.
 */
class VoiceBoost(
    sampleRate: Int,
    private val channels: Int,
    /** The gain to start from, in dB: that of the same show, played until now. */
    startingGainDb: Double = 0.0,
) {
    /** Whether the sound is changed; it fades in and out over 20 ms. */
    @Volatile var enabled = false

    /** The gain now, in dB. */
    var gainDb = startingGainDb
        private set

    private val highPass: Biquad
    private val presence: Biquad
    private val levelRate = rate(sampleRate, seconds = 0.4)
    private val releaseRate = rate(sampleRate, seconds = 0.1)
    private val fadeStep = 1 / (0.02 * sampleRate)
    private val step = (sampleRate / 100.0).roundToInt()

    private var meanSquare = 0.0
    private var inStep = 0
    private var lastLevel = Double.NEGATIVE_INFINITY

    // The gain goes from one to the other over a step.
    private var from = amplitude(startingGainDb)
    private var to = from
    private var limit = 1.0
    private var wetness = 0.0
    private val wet = DoubleArray(channels)

    init {
        val rate = sampleRate.toDouble()
        highPass = Biquad.highPass(rate, frequency = 80.0, q = 0.7071, channels)
        presence = Biquad.peak(rate, frequency = min(3000.0, 0.4 * rate), q = 0.9, gainDb = 3.0, channels)
    }

    /** Nothing to do: it is off, and has faded out. */
    val isIdle: Boolean get() = !enabled && wetness == 0.0

    /** Changes [frame], a sample of each channel from -1 to 1, in place. */
    fun process(frame: FloatArray) {
        if (isIdle) return
        if (wetness == 0.0) startAfresh()
        var square = 0.0
        for (channel in 0 until channels) {
            val sample = presence.next(highPass.next(frame[channel].toDouble(), channel), channel)
            wet[channel] = sample
            square += sample * sample
        }
        meanSquare += levelRate * (square / channels - meanSquare)

        inStep++
        val gain = from + (to - from) * inStep / step
        if (inStep == step) nextStep()

        var peak = 0.0
        for (channel in 0 until channels) {
            wet[channel] *= gain
            peak = maxOf(peak, abs(wet[channel]))
        }
        limit += (1 - limit) * releaseRate
        if (peak * limit > CEILING) limit = CEILING / peak

        wetness = if (enabled) min(1.0, wetness + fadeStep) else maxOf(0.0, wetness - fadeStep)
        for (channel in 0 until channels) {
            val dry = frame[channel]
            frame[channel] = (dry + wetness * (wet[channel] * limit - dry)).toFloat()
        }
    }

    /** After a seek: what was heard before says nothing about what comes now, but the show is the same. */
    fun startAfresh() {
        highPass.clear()
        presence.clear()
        meanSquare = 0.0
        limit = 1.0
        inStep = 0
        lastLevel = Double.NEGATIVE_INFINITY
        from = amplitude(gainDb)
        to = from
    }

    private fun nextStep() {
        inStep = 0
        from = to
        val level = if (meanSquare > 0) 10 * log10(meanSquare) else Double.NEGATIVE_INFINITY
        val stops = lastLevel - level > FALL_DB_PER_STEP
        lastLevel = level
        if (level <= GATE_DB) return
        val wanted = (TARGET_DB - level).coerceIn(LOWEST_GAIN_DB, HIGHEST_GAIN_DB)
        if (stops && wanted > gainDb) return
        gainDb += (wanted - gainDb).coerceIn(-DOWN_DB_PER_STEP, UP_DB_PER_STEP)
        to = amplitude(gainDb)
    }

    private companion object {
        const val TARGET_DB = -18.0
        const val GATE_DB = -50.0
        const val LOWEST_GAIN_DB = -6.0
        const val HIGHEST_GAIN_DB = 15.0
        const val UP_DB_PER_STEP = 0.03
        const val DOWN_DB_PER_STEP = 0.12

        /** The level falls faster than this only when the sound stops. */
        const val FALL_DB_PER_STEP = 0.08
        const val CEILING = 0.891

        fun rate(
            sampleRate: Int,
            seconds: Double,
        ) = 1 - exp(-1 / (sampleRate * seconds))

        fun amplitude(db: Double) = 10.0.pow(db / 20)
    }
}

/** A second-order filter ("RBJ cookbook"), with a memory for each channel. */
private class Biquad(
    b0: Double,
    b1: Double,
    b2: Double,
    a0: Double,
    a1: Double,
    a2: Double,
    channels: Int,
) {
    private val b0 = b0 / a0
    private val b1 = b1 / a0
    private val b2 = b2 / a0
    private val a1 = a1 / a0
    private val a2 = a2 / a0
    private val first = DoubleArray(channels)
    private val second = DoubleArray(channels)

    fun next(
        sample: Double,
        channel: Int,
    ): Double {
        val out = b0 * sample + first[channel]
        first[channel] = b1 * sample - a1 * out + second[channel]
        second[channel] = b2 * sample - a2 * out
        return out
    }

    fun clear() {
        first.fill(0.0)
        second.fill(0.0)
    }

    companion object {
        fun highPass(
            sampleRate: Double,
            frequency: Double,
            q: Double,
            channels: Int,
        ): Biquad {
            val w = 2 * PI * frequency / sampleRate
            val alpha = sin(w) / (2 * q)
            val c = cos(w)
            return Biquad((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + alpha, -2 * c, 1 - alpha, channels)
        }

        fun peak(
            sampleRate: Double,
            frequency: Double,
            q: Double,
            gainDb: Double,
            channels: Int,
        ): Biquad {
            val w = 2 * PI * frequency / sampleRate
            val alpha = sin(w) / (2 * q)
            val c = cos(w)
            val a = 10.0.pow(gainDb / 40)
            return Biquad(1 + alpha * a, -2 * c, 1 - alpha * a, 1 + alpha / a, -2 * c, 1 - alpha / a, channels)
        }
    }
}
