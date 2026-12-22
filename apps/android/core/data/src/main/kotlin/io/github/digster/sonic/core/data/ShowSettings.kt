package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.model.EpisodeTrim
import kotlin.math.roundToInt

/**
 * A show's own settings, which sync with its subscription (`settings` in
 * subscriptions.json). Null means "as on this device": the speed chosen last,
 * no skips, what Settings says. The Mac's `ShowSettings`.
 */
data class ShowSettings(
    /** 0.5 to 3. */
    val playbackSpeed: Double? = null,
    /** Seconds skipped at the start of an episode, up to [LONGEST_SKIP]. */
    val skipIntroSec: Int? = null,
    /** Seconds skipped at its end. */
    val skipOutroSec: Int? = null,
    /** An `AutoDownload` value, or one a newer version wrote, which is kept. */
    val autoDownload: String? = null,
    val notifyNewEpisodes: Boolean? = null,
) {
    constructor(podcast: PodcastEntity) : this(
        podcast.playbackSpeed,
        podcast.skipIntroSec,
        podcast.skipOutroSec,
        podcast.autoDownload,
        podcast.notifyNewEpisodes,
    )

    /** What the skips leave of an episode. */
    val trim: EpisodeTrim get() = EpisodeTrim(skipIntroSec ?: 0, skipOutroSec ?: 0)

    /**
     * The settings as the contract takes them: within its limits, a speed on a
     * tenth, and a skip of nothing left out. A file outside them is refused whole.
     */
    internal fun normalised(): ShowSettings =
        copy(
            playbackSpeed = playbackSpeed?.takeIf(Double::isFinite)?.let(::speedOnTenth),
            skipIntroSec = skipIntroSec?.coerceAtMost(LONGEST_SKIP)?.takeIf { it > 0 },
            skipOutroSec = skipOutroSec?.coerceAtMost(LONGEST_SKIP)?.takeIf { it > 0 },
        )

    companion object {
        /** The contract's limit, in seconds. */
        const val LONGEST_SKIP = 600

        /** A speed within 0.5 to 3, on a tenth: 1.7f is 1.7000000476837158 as a double. */
        fun speedOnTenth(speed: Double): Double = (speed.coerceIn(0.5, 3.0) * 10).roundToInt() / 10.0
    }
}
