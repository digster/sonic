package io.github.digster.sonic.core.model

import java.time.DayOfWeek
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.TemporalAdjusters

/** What the stats are of. */
enum class StatsPeriod { WEEK, MONTH, YEAR, ALL }

/**
 * Listening added up over a period. The rules and their cases are shared with
 * the Mac (fixtures/listening-stats).
 */
data class ListeningStats(
    /** The period's parts, in order: days, months or years. Those with nothing are there too. */
    val bars: List<Bar>,
    /** The most time first. */
    val shows: List<ShowTime>,
    /** How many different episodes were heard, and how many of them to the end. */
    val episodes: Int,
    val finished: Int,
    /** Whether anything was heard before the period. */
    val hasEarlier: Boolean,
) {
    val listenedSec: Long get() = bars.sumOf { it.listenedSec }

    data class Bar(
        /** Its first day. */
        val start: LocalDate,
        val listenedSec: Long,
    )

    data class ShowTime(
        val podcastId: String,
        val listenedSec: Long,
    )

    companion object {
        /** The stats of the [period] that the day [on] is in. */
        fun of(
            stretches: List<ListeningStretch>,
            period: StatsPeriod,
            on: LocalDate,
            zone: ZoneId,
            firstDayOfWeek: DayOfWeek,
        ): ListeningStats {
            val days = stretches.map { Instant.ofEpochMilli(it.startedAt).atZone(zone).toLocalDate() }
            val starts = starts(period, on, firstDayOfWeek, firstHeard = days.minOrNull())
            val first = starts.firstOrNull()
            val end = first?.let { end(period, on, it) }
            val heard = stretches.zip(days).filter { (_, day) -> first != null && day >= first && day < end }
            val byBar = heard.groupBy { (_, day) -> starts.last { it <= day } }
            return ListeningStats(
                bars = starts.map { start -> Bar(start, byBar[start].orEmpty().sumOf { it.first.listenedSec }) },
                shows =
                    heard
                        .groupBy({ it.first.episode.podcastId }, { it.first.listenedSec })
                        .map { (id, seconds) -> ShowTime(id, seconds.sum()) }
                        .sortedWith(compareByDescending<ShowTime> { it.listenedSec }.thenBy { it.podcastId }),
                episodes = heard.distinctBy { it.first.episode }.size,
                finished = heard.filter { it.first.completed }.distinctBy { it.first.episode }.size,
                hasEarlier = first != null && days.any { it < first },
            )
        }

        /** Where the period's parts start. */
        private fun starts(
            period: StatsPeriod,
            on: LocalDate,
            firstDayOfWeek: DayOfWeek,
            firstHeard: LocalDate?,
        ): List<LocalDate> =
            when (period) {
                StatsPeriod.WEEK -> {
                    val first = on.with(TemporalAdjusters.previousOrSame(firstDayOfWeek))
                    List(7) { first.plusDays(it.toLong()) }
                }

                StatsPeriod.MONTH -> {
                    List(on.lengthOfMonth()) { on.withDayOfMonth(it + 1) }
                }

                StatsPeriod.YEAR -> {
                    List(12) { LocalDate.of(on.year, it + 1, 1) }
                }

                StatsPeriod.ALL -> {
                    firstHeard?.let { (minOf(it.year, on.year)..on.year).map { year -> LocalDate.of(year, 1, 1) } }
                        ?: emptyList()
                }
            }

        /** The first day after the period. */
        private fun end(
            period: StatsPeriod,
            on: LocalDate,
            first: LocalDate,
        ): LocalDate =
            when (period) {
                StatsPeriod.WEEK -> first.plusDays(7)
                StatsPeriod.MONTH -> first.plusMonths(1)
                StatsPeriod.YEAR -> first.plusYears(1)
                StatsPeriod.ALL -> LocalDate.of(on.year + 1, 1, 1)
            }
    }
}
