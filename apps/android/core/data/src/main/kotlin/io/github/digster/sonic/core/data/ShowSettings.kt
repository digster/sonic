package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.sync.SyncRecords
import io.github.digster.sonic.core.model.ChapterSkips
import io.github.digster.sonic.core.model.EpisodeTrim
import io.github.digster.sonic.core.model.collapseWhiteSpace
import io.github.digster.sonic.core.model.trimWhiteSpace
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
    /** Words by which chapters are skipped (`ChapterSkips`), in the order they were added. */
    val skipChapters: List<String> = emptyList(),
) {
    constructor(podcast: PodcastEntity) : this(
        podcast.playbackSpeed,
        podcast.skipIntroSec,
        podcast.skipOutroSec,
        podcast.autoDownload,
        podcast.notifyNewEpisodes,
        SyncRecords.skipChapters(podcast.extrasJson),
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
            skipChapters = skipChapters.mapNotNull(::chapterRule).distinct(),
        )

    companion object {
        /** The contract's limit, in seconds. */
        const val LONGEST_SKIP = 600

        /** The contract's limit for the words of a chapter to skip, in code points. */
        private const val LONGEST_RULE = 200

        /** [words] as a rule for chapters, or null when they would mean none. */
        fun chapterRule(words: String): String? {
            val clean = words.collapseWhiteSpace()
            val end = minOf(LONGEST_RULE, clean.codePointCount(0, clean.length))
            // A rule means a chapter called just like it, unless there is no word in it.
            return clean.substring(0, clean.offsetByCodePoints(0, end)).trimWhiteSpace().takeIf {
                ChapterSkips.matches(it, it)
            }
        }

        /** A speed within 0.5 to 3, on a tenth: 1.7f is 1.7000000476837158 as a double. */
        fun speedOnTenth(speed: Double): Double = (speed.coerceIn(0.5, 3.0) * 10).roundToInt() / 10.0
    }
}
