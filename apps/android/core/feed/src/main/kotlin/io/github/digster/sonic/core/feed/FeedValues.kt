package io.github.digster.sonic.core.feed

import java.math.BigInteger
import java.time.DateTimeException
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneOffset

/**
 * Turning feed text into values (fixtures/feeds/README.md, "Values"). A port of
 * `tools/src/sonic_tools/feeds/values.py`: every function takes an element's text
 * (or null) and returns a value or null, never throwing. Every pattern is
 * ASCII-only (digits are 0-9) and matches the whole string.
 */
internal object FeedValues {
    const val MAX_INT32 = Int.MAX_VALUE.toLong()
    const val MAX_SAFE_INTEGER = (1L shl 53) - 1

    private val XML_SPACE_RUN = Regex("[ \\t\\r\\n]+")
    private val ENTITY = Regex("&(?:#([0-9]+)|#[xX]([0-9A-Fa-f]+)|(amp|lt|gt|quot|apos));")
    private val NAMED = mapOf("amp" to "&", "lt" to "<", "gt" to ">", "quot" to "\"", "apos" to "'")
    private val HTTP_URL = Regex("[Hh][Tt][Tt][Pp][Ss]?://[^ \\t\\r\\n]+")
    private val DIGITS = Regex("[0-9]+")
    private val DURATION =
        Regex("(?:([0-9]+)|([0-9]+):([0-5]?[0-9])|([0-9]+):([0-5]?[0-9]):([0-5]?[0-9]))(?:\\.[0-9]+)?")

    // "Tue, 15 Dec 2026 12:00:00 +0000" and its variants; see the README for the grammar.
    private const val SPACE = "[ \\t\\n\\x0B\\f\\r]" // the ASCII whitespace of Python's \s (re.ASCII)
    private val RFC822 =
        Regex(
            "(?:[A-Za-z]+$SPACE*,?$SPACE*)?" +
                "([0-9]{1,2})$SPACE+([A-Za-z]{3,})\\.?$SPACE+([0-9]{4}|[0-9]{2})$SPACE+" +
                "([0-9]{1,2}):([0-9]{2})(?::([0-9]{2}))?" +
                "(?:$SPACE*([A-Za-z]+|[+-][0-9]{2}:?[0-9]{2}))?",
        )
    private val ISO =
        Regex(
            "([0-9]{4})-([0-9]{2})-([0-9]{2})" +
                "(?:[Tt ]([0-9]{2}):([0-9]{2})(?::([0-9]{2})(?:\\.([0-9]+))?)?" +
                "$SPACE*([Zz]|[+-][0-9]{2}:?[0-9]{2})?)?",
        )
    private val MONTHS =
        listOf(
            "january",
            "february",
            "march",
            "april",
            "may",
            "june",
            "july",
            "august",
            "september",
            "october",
            "november",
            "december",
        )

    /** RFC 822 zone names (plus UTC), in minutes east of UTC; other letters read as UTC. */
    private val ZONES =
        mapOf(
            "UT" to 0,
            "UTC" to 0,
            "GMT" to 0,
            "Z" to 0,
            "EST" to -300,
            "EDT" to -240,
            "CST" to -360,
            "CDT" to -300,
            "MST" to -420,
            "MDT" to -360,
            "PST" to -480,
            "PDT" to -420,
        )
    private val FIRST = LocalDateTime.of(1, 1, 1, 0, 0).toInstant(ZoneOffset.UTC)
    private val LAST = LocalDateTime.of(9999, 12, 31, 23, 59, 59, 999_000_000).toInstant(ZoneOffset.UTC)

    private fun isXmlSpace(char: Char) = char == ' ' || char == '\t' || char == '\r' || char == '\n'

    /** Strips XML whitespace from both ends; empty becomes null. */
    fun trim(text: String?): String? = text?.trim(::isXmlSpace)?.ifEmpty { null }

    /** One line: runs of XML whitespace become one space, ends trimmed. */
    fun line(text: String?): String? = text?.let { trim(XML_SPACE_RUN.replace(it, " ")) }

    /** One more level of character references, left to right, as in titles. */
    fun decodeOnce(text: String): String =
        ENTITY.replace(text) { match ->
            val (decimal, hexadecimal, name) = match.destructured
            if (name.isNotEmpty()) return@replace NAMED.getValue(name)
            val code = if (decimal.isNotEmpty()) BigInteger(decimal) else BigInteger(hexadecimal, 16)
            val valid = code.signum() > 0 && code <= BigInteger.valueOf(0x10FFFF) && code.toInt() !in 0xD800..0xDFFF
            if (valid) String(Character.toChars(code.toInt())) else match.value
        }

    /** Titles and names: decode once more, then make one line. */
    fun titleText(text: String?): String? = text?.let { line(decodeOnce(it)) }

    fun httpUrl(text: String?): String? = trim(text)?.takeIf { HTTP_URL.matches(it) }

    fun keyword(
        text: String?,
        allowed: Set<String>,
    ): String? = trim(text)?.lowercase()?.takeIf { it in allowed }

    fun explicitFlag(text: String?): Boolean? =
        when (trim(text)?.lowercase()) {
            "yes", "true", "explicit" -> true
            "no", "false", "clean" -> false
            else -> null
        }

    fun wholeNumber(
        text: String?,
        maximum: Long = MAX_INT32,
        zero: Boolean = true,
    ): Long? {
        val value = trim(text)?.takeIf { DIGITS.matches(it) } ?: return null
        val number = BigInteger(value)
        if (number > BigInteger.valueOf(maximum) || (number.signum() == 0 && !zero)) return null
        return number.toLong()
    }

    /** `itunes:duration` in whole seconds; zero, too large or any other form is null. */
    fun durationSeconds(text: String?): Long? {
        val groups = trim(text)?.let(DURATION::matchEntire)?.groupValues ?: return null

        fun part(index: Int) = BigInteger(groups[index])
        val sixty = BigInteger.valueOf(60)
        val total =
            when {
                groups[1].isNotEmpty() -> part(1)
                groups[2].isNotEmpty() -> part(2) * sixty + part(3)
                else -> (part(4) * sixty + part(5)) * sixty + part(6)
            }
        return total.takeIf { it.signum() > 0 && it <= BigInteger.valueOf(MAX_INT32) }?.toLong()
    }

    private fun monthNumber(token: String): Int? {
        val lower = token.lowercase()
        return MONTHS.indexOfFirst { it.startsWith(lower) }.takeIf { it >= 0 }?.plus(1)
    }

    /** Minutes east of UTC; null if a numeric offset is malformed. */
    private fun offsetMinutes(zone: String): Int? {
        if (zone.isEmpty()) return 0
        if (zone[0] == '+' || zone[0] == '-') {
            val digits = zone.substring(1).replace(":", "")
            val hours = digits.substring(0, 2).toInt()
            val minutes = digits.substring(2).toInt()
            if (hours > 23 || minutes > 59) return null
            return (if (zone[0] == '+') 1 else -1) * (hours * 60 + minutes)
        }
        return ZONES[zone.uppercase()] ?: 0
    }

    private fun build(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int,
        second: Int,
        millis: Int,
        offset: Int,
    ): Instant? {
        if (year < 1) return null
        val local =
            try {
                LocalDateTime.of(year, month, day, hour, minute, second, millis * 1_000_000)
            } catch (_: DateTimeException) {
                return null // 30 February, hour 24, second 60…
            }
        return local.toInstant(ZoneOffset.UTC).minusSeconds(offset * 60L).takeIf { it in FIRST..LAST }
    }

    /** A `pubDate` as an instant (milliseconds), or null. */
    fun feedDate(text: String?): Instant? {
        val value = trim(text) ?: return null
        RFC822.matchEntire(value)?.groupValues?.let { g ->
            val month = monthNumber(g[2]) ?: return null
            val offset = offsetMinutes(g[7]) ?: return null
            var year = g[3].toInt()
            if (g[3].length == 2) year += if (year < 50) 2000 else 1900
            return build(year, month, g[1].toInt(), g[4].toInt(), g[5].toInt(), g[6].ifEmpty { "0" }.toInt(), 0, offset)
        }
        ISO.matchEntire(value)?.groupValues?.let { g ->
            val offset = offsetMinutes(g[8].takeUnless { it == "Z" || it == "z" } ?: "") ?: return null
            val millis = g[7].take(3).padEnd(3, '0').toInt()
            return build(
                g[1].toInt(),
                g[2].toInt(),
                g[3].toInt(),
                g[4].ifEmpty { "0" }.toInt(),
                g[5].ifEmpty { "0" }.toInt(),
                g[6].ifEmpty { "0" }.toInt(),
                millis,
                offset,
            )
        }
        return null
    }
}
