package io.github.digster.sonic.core.data.transcripts

import io.github.digster.sonic.core.data.transcripts.TranscriptReader.Piece
import io.github.digster.sonic.core.model.asciiLowercase

/**
 * The units of an HTML transcript (fixtures/transcripts): the text of each block,
 * with the speaker (`cite`) and the time (`time`) that came before it. A scan over
 * the tags is enough for that, and says the same on both platforms, which their own
 * HTML readers would not.
 */
internal object TranscriptHtml {
    /** Tags whose content is no text of the transcript. */
    private val LEFT_OUT = setOf("script", "style", "head", "h1", "h2", "h3", "h4", "h5", "h6")

    /** Tags that say nothing about where a text ends. */
    private val INLINE =
        setOf("a", "abbr", "b", "em", "font", "i", "mark", "q", "s", "small", "span", "strong", "sub", "sup", "u")

    fun units(html: String): List<Piece> {
        val units = mutableListOf<Piece>()
        val text = StringBuilder()
        var speaker: String? = null
        var start: Long? = null

        /** Ends the text so far, and says what it was. */
        fun take(): String = TranscriptReader.clean(text.toString()).also { text.clear() }

        fun end() {
            val block = take()
            if (block.isEmpty()) return
            units += Piece(start, speaker, block)
            speaker = null
            start = null
        }
        var at = 0
        while (at < html.length) {
            val open = html.indexOf('<', at)
            if (open < 0) {
                text.append(html, at, html.length)
                break
            }
            text.append(html, at, open)
            if (html.startsWith("<!--", open)) {
                at = html.indexOf("-->", open).let { if (it < 0) html.length else it + 3 }
                continue
            }
            val next = html.getOrNull(open + 1)
            if (next == null || !(next == '/' || next == '!' || next in 'a'..'z' || next in 'A'..'Z')) {
                text.append('<') // a sign of less, not a tag
                at = open + 1
                continue
            }
            val close = html.indexOf('>', open)
            if (close < 0) break
            at = close + 1
            val closing = next == '/'
            val name =
                html
                    .substring(if (closing) open + 2 else open + 1, close)
                    .takeWhile { it in 'a'..'z' || it in 'A'..'Z' || it in '0'..'9' }
                    .asciiLowercase()
            when {
                name in INLINE -> {
                    // The text goes on.
                }

                name == "br" -> {
                    text.append(' ')
                }

                closing && name == "cite" -> {
                    speaker = take().ifEmpty { null }
                }

                closing && name == "time" -> {
                    start = TranscriptReader.time(take())
                }

                !closing && name in LEFT_OUT -> {
                    end()
                    at = after(html, at, name)
                }

                else -> {
                    end()
                }
            }
        }
        end()
        return units
    }

    /** Where the element [name], whose content starts at [from], is over. */
    private fun after(
        html: String,
        from: Int,
        name: String,
    ): Int {
        val end = html.indexOf("</$name", from, ignoreCase = true)
        if (end < 0) return html.length
        return html.indexOf('>', end).let { if (it < 0) html.length else it + 1 }
    }
}
