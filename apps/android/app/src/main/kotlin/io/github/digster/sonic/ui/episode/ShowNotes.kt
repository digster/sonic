package io.github.digster.sonic.ui.episode

import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.fromHtml

/**
 * Show notes as styled text, as the plan asks: "Show notes with working links
 * and tappable timestamps".
 *
 * - HTML (the usual case) keeps its formatting; plain text keeps its line breaks.
 * - Links survive only for web and mail addresses: a feed is someone else's
 *   text, and `javascript:` or `intent:` links have no business in it.
 * - Bare web addresses in the text become links too.
 * - Timestamps such as 12:34 or 1:02:03 become links that play the episode
 *   from that moment ([onTimestamp] gets the second), unless they lie past its
 *   end or read as a clock time ("10:30 am").
 */
object ShowNotes {
    private val SAFE_SCHEMES = listOf("https://", "http://", "mailto:")

    /** Some tag, entity or element: the text is HTML rather than plain. */
    private val HTML = Regex("""<[a-zA-Z/!][^>]*>|&[a-zA-Z#][a-zA-Z0-9]*;""")
    private val BARE_URL = Regex("""https?://[^\s<>"']+""")

    /** h:mm:ss or m:ss, not inside a longer run of digits and colons, and not a clock time. */
    private val TIMESTAMP =
        Regex(
            """(?<![\d:])(?:(\d{1,2}):)?(\d{1,2}):(\d{2})(?![\d:])(?!\s?[aApP]\.?[mM]\b)""",
        )

    fun format(
        notes: String,
        durationSec: Long?,
        linkStyles: TextLinkStyles,
        onTimestamp: (Long) -> Unit,
    ): AnnotatedString {
        val html = if (HTML.containsMatchIn(notes)) notes else plainToHtml(notes)
        val parsed = AnnotatedString.fromHtml(html.trim())
        // Rebuild without the parsed links, then add back only the safe ones.
        val kept =
            parsed
                .getLinkAnnotations(0, parsed.length)
                .filter { range ->
                    val url = (range.item as? LinkAnnotation.Url)?.url ?: return@filter false
                    SAFE_SCHEMES.any { url.startsWith(it, ignoreCase = true) }
                }
        val text = parsed.text
        return buildAnnotatedString {
            append(AnnotatedString(text, parsed.spanStyles, parsed.paragraphStyles))
            kept.forEach {
                addLink(
                    LinkAnnotation.Url((it.item as LinkAnnotation.Url).url, linkStyles),
                    it.start,
                    it.end,
                )
            }
            val taken = kept.map { it.start until it.end }.toMutableList()

            fun free(range: IntRange) = taken.none { it.first <= range.last && range.first <= it.last }
            BARE_URL.findAll(text).forEach { match ->
                val url = match.value.trimEnd('.', ',', ';', ':', '!', '?', ')', ']')
                val range = match.range.first until match.range.first + url.length
                if (free(range)) {
                    addLink(LinkAnnotation.Url(url, linkStyles), range.first, range.last + 1)
                    taken += range
                }
            }
            TIMESTAMP.findAll(text).forEach { match ->
                val seconds = seconds(match) ?: return@forEach
                if (durationSec != null && seconds > durationSec) return@forEach
                if (!free(match.range)) return@forEach
                addLink(
                    LinkAnnotation.Clickable("t=$seconds", linkStyles) { onTimestamp(seconds) },
                    match.range.first,
                    match.range.last + 1,
                )
            }
        }
    }

    /** The second a timestamp names, or null when its minutes or seconds are not a time. */
    internal fun seconds(match: MatchResult): Long? {
        val (h, m, s) = match.destructured
        val hours = h.toLongOrNull() ?: 0
        val minutes = m.toLong()
        val secs = s.toLong()
        if (secs > 59 || (h.isNotEmpty() && minutes > 59)) return null
        return hours * 3600 + minutes * 60 + secs
    }

    /** Plain text as HTML: escaped, with its line breaks kept. */
    private fun plainToHtml(text: String): String =
        text
            .replace("&", "&amp;")
            .replace("<", "&lt;")
            .replace(">", "&gt;")
            .replace("\r\n", "\n")
            .replace("\n", "<br>")
}
