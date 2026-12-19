package io.github.digster.sonic.ui.components

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Small text helpers for episode lists. */
object Formatting {
    /** "4 Dec", or "4 Dec 2025" outside the current year. */
    fun date(
        epochMillis: Long?,
        zone: ZoneId = ZoneId.systemDefault(),
        today: Instant = Instant.now(),
        locale: Locale = Locale.getDefault(),
    ): String? {
        val day = Instant.ofEpochMilli(epochMillis ?: return null).atZone(zone).toLocalDate()
        val pattern = if (day.year == today.atZone(zone).year) "d MMM" else "d MMM yyyy"
        return DateTimeFormatter.ofPattern(pattern, locale).format(day)
    }

    /** "44 min", "1 h 5 min", "45 s". */
    fun duration(seconds: Long?): String? {
        if (seconds == null || seconds <= 0) return null
        val hours = seconds / 3600
        val minutes = (seconds % 3600) / 60
        return when {
            hours > 0 && minutes > 0 -> "$hours h $minutes min"
            hours > 0 -> "$hours h"
            minutes > 0 -> "$minutes min"
            else -> "$seconds s"
        }
    }

    /** "12 min left" for an episode in progress. */
    fun remaining(
        positionSec: Long,
        durationSec: Long?,
    ): String? = durationSec?.let { duration((it - positionSec).coerceAtLeast(0)) }?.let { "$it left" }
}
