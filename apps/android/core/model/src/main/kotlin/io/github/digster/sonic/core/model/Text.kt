package io.github.digster.sonic.core.model

/**
 * Text rules the shared fixtures use. "White space" is Unicode's White_Space
 * property, exactly: Kotlin's `Char.isWhitespace` (and so `String.trim()`) also
 * counts U+001C to U+001F and leaves out U+0085, and `lowercase()` folds the
 * Kelvin sign into `k`, so neither matches the reference (tools/sonic_tools/discovery.py).
 * Every White_Space character is in the Basic Multilingual Plane, so a `Char` test is exact.
 */
object Text {
    /** Whether [char] has Unicode's White_Space property. */
    fun isWhiteSpace(char: Char): Boolean =
        when (char) {
            '\t', '\n', '\u000B', '\u000C', '\r', ' ', '\u0085', '\u00A0', '\u1680' -> true
            in '\u2000'..'\u200A' -> true
            '\u2028', '\u2029', '\u202F', '\u205F', '\u3000' -> true
            else -> false
        }
}

/** The text without leading and trailing White_Space. */
fun String.trimWhiteSpace(): String = trim(Text::isWhiteSpace)

/** The text trimmed, with each run of White_Space made one space. */
fun String.collapseWhiteSpace(): String {
    val out = StringBuilder(length)
    var pendingSpace = false
    for (char in trimWhiteSpace()) {
        if (Text.isWhiteSpace(char)) {
            pendingSpace = true
            continue
        }
        if (pendingSpace) {
            out.append(' ')
            pendingSpace = false
        }
        out.append(char)
    }
    return out.toString()
}

/** Whether any character is White_Space. */
fun String.hasWhiteSpace(): Boolean = any(Text::isWhiteSpace)

/** The text with ASCII capitals made small and nothing else changed. */
fun String.asciiLowercase(): String =
    String(
        CharArray(length) {
            this[it].let { c ->
                if (c in
                    'A'..'Z'
                ) {
                    c + 32
                } else {
                    c
                }
            }
        },
    )

/** Whether the text starts with [prefix], ignoring the case of ASCII letters only. */
fun String.startsWithAsciiIgnoringCase(prefix: String): Boolean =
    length >= prefix.length && substring(0, prefix.length).asciiLowercase() == prefix.asciiLowercase()
