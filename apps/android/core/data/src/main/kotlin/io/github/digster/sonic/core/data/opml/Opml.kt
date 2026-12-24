package io.github.digster.sonic.core.data.opml

import android.util.Xml
import io.github.digster.sonic.core.model.CodePointOrder
import io.github.digster.sonic.core.model.SearchTerms
import io.github.digster.sonic.core.model.collapseWhiteSpace
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserException
import java.io.ByteArrayInputStream
import java.io.IOException
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale

/** One show listed in an OPML file. */
data class OpmlOutline(
    val feedUrl: String,
    val title: String?,
)

class OpmlException(
    message: String,
) : Exception(message)

/** A followed show, as an export writes it; [link] is its website. */
data class OpmlShow(
    val feedUrl: String,
    val title: String?,
    val link: String?,
    val folder: String?,
)

/** OPML subscription lists, which podcast apps pass their shows on in. */
object Opml {
    /**
     * Reads the shows from a list, such as the one `sonic-tools spotify-import`
     * writes or another podcast app exports: every `outline` with an `xmlUrl`, at
     * any depth (folders nest outlines), in order, each feed once.
     */
    fun read(data: ByteArray): List<OpmlOutline> {
        val parser = Xml.newPullParser()
        try {
            parser.setInput(ByteArrayInputStream(data), null) // encoding from the document
            val found = LinkedHashMap<String, OpmlOutline>()
            var sawOpml = false
            while (parser.next() != XmlPullParser.END_DOCUMENT) {
                if (parser.eventType != XmlPullParser.START_TAG) continue
                if (parser.depth == 1) sawOpml = parser.name == "opml"
                if (parser.name != "outline") continue
                val url = parser.getAttributeValue(null, "xmlUrl")?.trim()?.takeIf { it.isNotEmpty() } ?: continue
                val title = (parser.getAttributeValue(null, "title") ?: parser.getAttributeValue(null, "text"))?.trim()
                found.putIfAbsent(url, OpmlOutline(url, title?.ifEmpty { null }))
            }
            if (!sawOpml) throw OpmlException("not an OPML file")
            return found.values.toList()
        } catch (error: XmlPullParserException) {
            throw OpmlException("not well-formed: ${error.message}")
        } catch (error: IOException) {
            throw OpmlException("could not be read: ${error.message}")
        }
    }

    /**
     * Writes [shows], given in any order, as a list made at [madeAt] (milliseconds
     * since 1970): the folders with their shows, then the shows in none. The rules
     * and their cases are shared with the Mac (fixtures/opml-export), so the same
     * library gives the same file from either app.
     */
    fun write(
        shows: List<OpmlShow>,
        madeAt: Long,
    ): String {
        val exported = shows.map(::ExportedShow).sortedBy { it.order }
        val (loose, held) = exported.partition { it.folder == null }
        val lines =
            buildList {
                add("""<?xml version="1.0" encoding="UTF-8"?>""")
                add("""<opml version="2.0">""")
                add("  <head>")
                add("    <title>Sonic subscriptions</title>")
                add("    <dateCreated>${RFC_822.format(Instant.ofEpochMilli(madeAt))}</dateCreated>")
                add("  </head>")
                add("  <body>")
                for ((folder, its) in held.groupBy { it.folder!! }.toSortedMap(compareBy { SortKey(it) })) {
                    val name = escaped(folder)
                    add("""    <outline text="$name" title="$name">""")
                    its.forEach { add("      ${it.outline}") }
                    add("    </outline>")
                }
                loose.forEach { add("    ${it.outline}") }
                add("  </body>")
                add("</opml>")
            }
        return lines.joinToString("") { "$it\n" }
    }

    /**
     * Text by how it reads once folded, as a search folds it, then by what it is,
     * then by a show's address. The system's own order for titles depends on the
     * language, so the two apps would not agree on it.
     */
    private class SortKey(
        text: String,
        address: String = "",
    ) : Comparable<SortKey> {
        private val parts = listOf(SearchTerms.reading(text), text, address)

        override fun compareTo(other: SortKey): Int =
            parts.indices.firstNotNullOfOrNull { part ->
                CodePointOrder.compare(parts[part], other.parts[part]).takeIf { it != 0 }
            } ?: 0
    }

    /** A show with its text made ready to be written. */
    private class ExportedShow(
        show: OpmlShow,
    ) {
        private val title = written(show.title) ?: show.feedUrl
        val folder = written(show.folder)
        val order = SortKey(title, show.feedUrl)
        val outline =
            buildString {
                val text = escaped(title)
                append("""<outline type="rss" text="$text" title="$text" xmlUrl="${escaped(show.feedUrl)}"""")
                show.link?.let { append(""" htmlUrl="${escaped(it)}"""") }
                append("/>")
            }
    }

    /** A title or a folder's name without what XML 1.0 cannot hold, on one line; null when nothing is left. */
    private fun written(text: String?): String? {
        val kept = StringBuilder(text?.length ?: return null)
        text.codePoints().filter(::isAllowedInXml).forEach(kept::appendCodePoint)
        return kept.toString().collapseWhiteSpace().ifEmpty { null }
    }

    /** XML 1.0's `Char`; half a surrogate pair on its own is none. */
    private fun isAllowedInXml(code: Int): Boolean =
        when (code) {
            0x9, 0xA, 0xD, in 0x20..0xD7FF, in 0xE000..0xFFFD, in 0x10000..0x10FFFF -> true
            else -> false
        }

    /** [text] between double quotes. */
    private fun escaped(text: String): String =
        text
            .replace("&", "&amp;")
            .replace("<", "&lt;")
            .replace(">", "&gt;")
            .replace("\"", "&quot;")

    /**
     * The date as OPML has it, in English and GMT whatever the phone is set to.
     * Not `RFC_1123_DATE_TIME`, which writes the first of a month with one digit.
     */
    private val RFC_822 =
        DateTimeFormatter.ofPattern("EEE, dd MMM yyyy HH:mm:ss 'GMT'", Locale.ENGLISH).withZone(ZoneOffset.UTC)
}
