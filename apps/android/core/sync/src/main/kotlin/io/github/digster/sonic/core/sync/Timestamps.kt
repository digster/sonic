package io.github.digster.sonic.core.sync

import java.time.DateTimeException
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.util.Locale

/**
 * Timestamps in the Drive files (schema/README.md, "Timestamps").
 *
 * Reading is tolerant: any RFC 3339 date-time, `Z` or an offset, any number of
 * fractional digits (truncated to milliseconds). Writing is strict: UTC, three
 * fractional digits, `Z`. A value must be a real moment within years 1 to 9999.
 */
object Timestamps {
    // matchEntire: the whole string, so a trailing newline does not match. [0-9]: ASCII digits only.
    private val RFC3339 =
        Regex(
            "([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}):([0-9]{2}):([0-9]{2})" +
                "(?:\\.([0-9]+))?(?:Z|([+-])([0-9]{2}):([0-9]{2}))",
        )
    private val FIRST = LocalDateTime.of(1, 1, 1, 0, 0).toInstant(ZoneOffset.UTC)
    private val LAST = LocalDateTime.of(9999, 12, 31, 23, 59, 59, 999_000_000).toInstant(ZoneOffset.UTC)

    /** Parses a timestamp; throws [IllegalArgumentException] if it is not one. */
    fun parse(text: String): Instant {
        val groups =
            RFC3339.matchEntire(text)?.groupValues ?: throw IllegalArgumentException("not an RFC 3339 timestamp: $text")
        val (year, month, day, hour, minute, second) = groups.subList(1, 7).map { it.toInt() }
        val millis = groups[7].take(3).padEnd(3, '0').toInt()
        val offsetMinutes =
            if (groups[8].isEmpty()) {
                0
            } else {
                val hours = groups[9].toInt()
                val minutes = groups[10].toInt()
                require(hours <= 23 && minutes <= 59) { "offset out of range: $text" }
                (if (groups[8] == "-") -1 else 1) * (hours * 60 + minutes)
            }
        require(year >= 1) { "year 0 is out of range: $text" }
        val local =
            try {
                LocalDateTime.of(year, month, day, hour, minute, second, millis * 1_000_000)
            } catch (error: DateTimeException) {
                throw IllegalArgumentException("not a real date-time: $text", error)
            }
        val instant = local.toInstant(ZoneOffset.UTC).minusSeconds(offsetMinutes * 60L)
        require(instant in FIRST..LAST) { "outside years 1 to 9999 in UTC: $text" }
        return instant
    }

    /** The canonical form: `2026-12-18T18:03:00.000Z`. */
    fun format(instant: Instant): String {
        val utc = LocalDateTime.ofInstant(instant, ZoneOffset.UTC)
        return String.format(
            Locale.ROOT,
            "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ",
            utc.year,
            utc.monthValue,
            utc.dayOfMonth,
            utc.hour,
            utc.minute,
            utc.second,
            utc.nano / 1_000_000,
        )
    }

    fun canonical(text: String): String = format(parse(text))

    /** The current time at millisecond precision, like every stored time. */
    fun now(): Instant = Instant.ofEpochMilli(System.currentTimeMillis())

    private operator fun <T> List<T>.component6(): T = this[5]
}
