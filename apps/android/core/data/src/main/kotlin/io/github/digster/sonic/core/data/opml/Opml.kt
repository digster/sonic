package io.github.digster.sonic.core.data.opml

import android.util.Xml
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserException
import java.io.ByteArrayInputStream
import java.io.IOException

/** One show listed in an OPML file. */
data class OpmlOutline(
    val feedUrl: String,
    val title: String?,
)

class OpmlException(
    message: String,
) : Exception(message)

/**
 * Reads the shows from an OPML subscription list, such as the one
 * `sonic-tools spotify-import` writes or another podcast app exports: every
 * `outline` with an `xmlUrl`, at any depth (folders nest outlines), in order,
 * each feed once.
 */
object Opml {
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
}
