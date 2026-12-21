package io.github.digster.sonic.core.directory

import io.github.digster.sonic.core.model.asciiLowercase
import io.github.digster.sonic.core.model.collapseWhiteSpace
import io.github.digster.sonic.core.model.trimWhiteSpace

/** The show a Spotify page names, read from its link-preview tags. */
data class SpotifyShowName(
    val title: String,
    /** Only a show's own page names its publisher. */
    val publisher: String?,
)

/**
 * Reads a Spotify show or episode page by the rules of
 * fixtures/directory/README.md ("Spotify pages"); a port of
 * `discovery.read_spotify_page` in tools/ and `SpotifyPage` on the Mac.
 *
 * Spotify shares no feed addresses and its API needs a signed-in account, but
 * every show and episode has a public page whose `og:` tags name the show.
 * (Its oEmbed endpoint gives a show's latest episode title, so it is no use.)
 */
object SpotifyPage {
    /** The kind of link a page was fetched for. */
    enum class Link(
        val key: String,
    ) {
        SHOW("spotify-show"),
        EPISODE("spotify-episode"),
    }

    private const val MIDDLE_DOT = '\u00B7'
    private val NAMED = mapOf("amp" to "&", "lt" to "<", "gt" to ">", "quot" to "\"", "apos" to "'", "nbsp" to "\u00A0")

    /** The show the page names, or null when it names none. */
    fun read(
        html: String,
        link: Link,
    ): SpotifyShowName? {
        val meta = metaContent(html)
        val parts = meta["og:description"].orEmpty().split(MIDDLE_DOT).map { it.trimWhiteSpace() }
        val title: String?
        var publisher: String? = null
        when (link) {
            Link.EPISODE -> {
                // A show's name may hold a middle dot: everything but the last part ("Episode").
                title = if (parts.size >= 2) parts.dropLast(1).joinToString(" $MIDDLE_DOT ") else null
            }

            Link.SHOW -> {
                title = meta["og:title"]
                if (parts.size >= 2 && parts[0] == "Podcast" && parts[1].isNotEmpty()) publisher = parts[1]
            }
        }
        if (title.isNullOrEmpty()) return null
        return SpotifyShowName(title, publisher)
    }

    // ---------------------------------------------------------------- tags

    private fun isHtmlSpace(char: Char): Boolean =
        char == ' ' || char == '\t' || char == '\n' || char == '\u000C' || char == '\r'

    /**
     * The first `content` for each key (`property`, else `name`), decoded and
     * collapsed. The next search starts right after `<meta`, not after the tag: a
     * `<meta` inside an attribute value counts too, as in the reference.
     */
    internal fun metaContent(html: String): Map<String, String> {
        val found = mutableMapOf<String, String>()
        var index = 0
        while (true) {
            val start = nextMetaTag(html, index) ?: break
            index = start
            val attributes = attributesOfTag(html, start)
            val key = attributes["property"] ?: attributes["name"] ?: continue
            val content = attributes["content"] ?: continue
            if (key !in found) found[key] = decodeReferences(content).collapseWhiteSpace()
        }
        return found
    }

    /** Where the attributes of the next `<meta` (any case, then white space, `/` or `>`) start. */
    private fun nextMetaTag(
        html: String,
        from: Int,
    ): Int? {
        var index = from
        while (true) {
            val open = html.indexOf('<', index)
            if (open < 0 || open + 5 >= html.length) return null
            val after = open + 5
            val next = html[after]
            if (html.substring(open, after).asciiLowercase() == "<meta" &&
                (isHtmlSpace(next) || next == '/' || next == '>')
            ) {
                return after
            }
            index = open + 1
        }
    }

    /** A tag's attributes: names in ASCII lower case, the first value of a repeated name kept. */
    private fun attributesOfTag(
        html: String,
        start: Int,
    ): Map<String, String> {
        val attributes = mutableMapOf<String, String>()
        val n = html.length
        var i = start
        while (i < n) {
            val char = html[i]
            if (isHtmlSpace(char) || char == '/') {
                i++
                continue
            }
            if (char == '>') break
            val nameStart = i
            while (i < n && !isHtmlSpace(html[i]) && html[i] != '/' && html[i] != '>' && html[i] != '=') i++
            val name = html.substring(nameStart, i).asciiLowercase()
            var j = i
            while (j < n && isHtmlSpace(html[j])) j++
            var value = ""
            if (j < n && html[j] == '=') {
                j++
                while (j < n && isHtmlSpace(html[j])) j++
                if (j < n && (html[j] == '"' || html[j] == '\'')) {
                    val close = html.indexOf(html[j], j + 1).let { if (it < 0) n else it }
                    value = html.substring(j + 1, close)
                    i = minOf(close + 1, n)
                } else {
                    val valueStart = j
                    while (j < n && !isHtmlSpace(html[j]) && html[j] != '>') j++
                    value = html.substring(valueStart, j)
                    i = j
                }
            }
            attributes.putIfAbsent(name, value)
        }
        return attributes
    }

    // ---------------------------------------------------------------- character references

    /**
     * Decodes `&#NN;`, `&#xHH;` and the six named references; anything else, and a
     * reference not closed by `;`, stays as written. A reference's body is only
     * ASCII letters, digits and `#`, so the scan for `;` stops at anything else.
     */
    internal fun decodeReferences(text: String): String {
        if ('&' !in text) return text
        val out = StringBuilder(text.length)
        var i = 0
        while (i < text.length) {
            if (text[i] == '&') {
                var end = i + 1
                while (end < text.length && (text[end].isAsciiLetterOrDigit() || text[end] == '#')) end++
                val decoded =
                    if (end < text.length && text[end] == ';' &&
                        end > i + 1
                    ) {
                        reference(text.substring(i + 1, end))
                    } else {
                        null
                    }
                if (decoded != null) {
                    out.append(decoded)
                    i = end + 1
                    continue
                }
            }
            out.append(text[i])
            i++
        }
        return out.toString()
    }

    /** The text a reference body (`amp`, `#39`, `#x27`) stands for, or null to leave it. */
    private fun reference(body: String): String? {
        if (!body.startsWith('#')) return if (body.all { it.isAsciiLetter() }) NAMED[body] else null
        val hex = body.length > 1 && (body[1] == 'x' || body[1] == 'X')
        val digits = body.substring(if (hex) 2 else 1)
        val valid = digits.isNotEmpty() && digits.all { if (hex) it.isAsciiHexDigit() else it in '0'..'9' }
        if (!valid) return null
        // Past U+10FFFF (or too long to hold) reads as the replacement character.
        val code = digits.toIntOrNull(if (hex) 16 else 10)
        if (code == null || code == 0 || code in 0xD800..0xDFFF || code > 0x10FFFF) return "\uFFFD"
        return String(Character.toChars(code))
    }

    private fun Char.isAsciiLetter(): Boolean = this in 'a'..'z' || this in 'A'..'Z'

    private fun Char.isAsciiLetterOrDigit(): Boolean = isAsciiLetter() || this in '0'..'9'

    private fun Char.isAsciiHexDigit(): Boolean = this in '0'..'9' || this in 'a'..'f' || this in 'A'..'F'
}
