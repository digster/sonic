package io.github.digster.sonic.core.model

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

/** One stretch of listening to one episode, as history keeps it. */
data class ListeningStretch(
    val episode: EpisodeRef,
    /** Milliseconds since 1970. */
    val startedAt: Long,
    val listenedSec: Long,
    val completed: Boolean,
)

/** What was heard of one episode on one day. */
data class HeardEpisode(
    val episode: EpisodeRef,
    /** When it was last started that day. */
    val lastStartedAt: Long,
    val listenedSec: Long,
    /** Whether its end was reached that day. */
    val finished: Boolean,
)

/** A day's listening, the episode started last first. */
data class ListeningDay(
    val date: LocalDate,
    val episodes: List<HeardEpisode>,
) {
    val listenedSec: Long get() = episodes.sumOf { it.listenedSec }
}

/** Listening history by day. The rule and its cases are shared with the Mac (fixtures/listening-days). */
object ListeningDays {
    /**
     * The days of [stretches] (in any order) in [zone], newest first. With [more]
     * before them, the oldest day may be missing some and is left out, unless it
     * is the only one.
     */
    fun of(
        stretches: List<ListeningStretch>,
        zone: ZoneId,
        more: Boolean = false,
    ): List<ListeningDay> {
        val days =
            stretches
                .groupBy { Instant.ofEpochMilli(it.startedAt).atZone(zone).toLocalDate() }
                .toSortedMap(reverseOrder())
                .map { (date, heard) -> ListeningDay(date, episodes(heard)) }
        return if (more && days.size > 1) days.dropLast(1) else days
    }

    private fun episodes(stretches: List<ListeningStretch>): List<HeardEpisode> =
        stretches
            .groupBy { it.episode }
            .map { (episode, heard) ->
                HeardEpisode(
                    episode,
                    lastStartedAt = heard.maxOf { it.startedAt },
                    listenedSec = heard.sumOf { it.listenedSec },
                    finished = heard.any { it.completed },
                )
            }.sortedWith(
                compareByDescending<HeardEpisode> { it.lastStartedAt }
                    .thenBy { it.episode.podcastId }
                    .thenBy(CodePointOrder) { it.episode.guid },
            )
}
