package io.github.digster.sonic.core.model

/**
 * What a show's skips leave of its episodes. The rules and their cases are
 * shared with the Mac (fixtures/show-skips). Times are whole seconds.
 */
data class EpisodeTrim(
    val introSec: Int = 0,
    val outroSec: Int = 0,
) {
    /** Where the intro ends in an episode of this length (null when it is not known); 0 without one. */
    fun introEnd(durationSec: Long?): Long = if (applies(durationSec)) introSec.toLong() else 0

    /** Where the outro begins; null without one, or when the length is not known. */
    fun outroStart(durationSec: Long?): Long? =
        durationSec?.takeIf { it > 0 && outroSec > 0 && applies(it) }?.let { it - outroSec }

    /** Where an episode left at [leftAtSec] goes on by itself: never within the intro. */
    fun start(
        leftAtSec: Long,
        durationSec: Long?,
    ): Long = maxOf(leftAtSec, introEnd(durationSec))

    /** Skips that would leave nothing of an episode are for longer ones. */
    private fun applies(durationSec: Long?): Boolean =
        durationSec == null || durationSec <= 0 || introSec.toLong() + outroSec < durationSec
}
