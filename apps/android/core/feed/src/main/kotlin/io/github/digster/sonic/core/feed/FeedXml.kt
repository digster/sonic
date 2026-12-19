package io.github.digster.sonic.core.feed

import android.util.Xml
import org.xmlpull.v1.XmlPullParser
import org.xmlpull.v1.XmlPullParserException
import java.io.IOException
import java.io.StringReader
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction
import java.nio.charset.IllegalCharsetNameException
import java.nio.charset.UnsupportedCharsetException

/** The bytes are not a feed: [kind] is `not-xml` or `not-rss` (fixtures/feeds/README.md). */
class FeedReadException(
    val kind: String,
    message: String,
) : Exception("$kind: $message")

/** An element of a parsed feed: just what the reader needs. */
internal class XmlElement(
    /** The namespace URI, empty for none. */
    val namespace: String,
    val name: String,
    /** Attributes without a namespace, by name. */
    val attributes: Map<String, String>,
) {
    val children = mutableListOf<Any>() // XmlElement or String (character data)

    /** All character data inside the element, in document order (ElementTree's itertext). */
    fun text(): String = StringBuilder().also(::appendText).toString()

    private fun appendText(out: StringBuilder) {
        for (child in children) {
            if (child is String) out.append(child) else (child as XmlElement).appendText(out)
        }
    }
}

/**
 * Bytes to an element tree, by the steps of fixtures/feeds/README.md ("Bytes and
 * XML"). A port of `decode_feed` and `_parse_xml` in the Python reference.
 *
 * Android's pull parser is more permissive than XML in five ways that the
 * contract does not allow, so they are checked here: references to forbidden
 * characters, duplicate attributes, content after the root element, a
 * document that ends inside an element, and attribute values whose tabs, LFs
 * and CRs are not normalised to spaces.
 */
internal object FeedXml {
    private val DECLARED_ENCODING =
        Regex("^<\\?xml[ \\t\\r\\n][^>]*?encoding[ \\t\\r\\n]*=[ \\t\\r\\n]*[\"']([A-Za-z][A-Za-z0-9._:-]*)[\"']")
    private val INTERNAL_SUBSET = Regex("<!DOCTYPE[^>\\[]*\\[")

    /** Characters XML 1.0 forbids anywhere: C0 controls but tab, LF and CR; U+FFFE; U+FFFF. */
    private fun forbidden(char: Char): Boolean =
        (char < '\u0020' && char != '\t' && char != '\n' && char != '\r') || char == '\uFFFE' || char == '\uFFFF'

    private fun isXmlSpace(char: Char) = char == ' ' || char == '\t' || char == '\r' || char == '\n'

    /** Step 1 to 3: decode strictly, then drop leading whitespace, fix line ends, remove forbidden characters. */
    fun decode(data: ByteArray): String {
        val (charset, offset) =
            when {
                data.startsWith(0xEF, 0xBB, 0xBF) -> Charsets.UTF_8 to 3
                data.startsWith(0xFF, 0xFE) -> Charsets.UTF_16LE to 2
                data.startsWith(0xFE, 0xFF) -> Charsets.UTF_16BE to 2
                else -> declaredCharset(data) to 0
            }
        val text =
            try {
                charset
                    .newDecoder()
                    .onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(data, offset, data.size - offset))
                    .toString()
            } catch (error: CharacterCodingException) {
                throw FeedReadException("not-xml", "not valid ${charset.name()}: $error")
            }
        return text
            .trimStart(::isXmlSpace)
            .replace("\r\n", "\n")
            .replace('\r', '\n')
            .filterNot(::forbidden)
    }

    private fun ByteArray.startsWith(vararg bytes: Int): Boolean =
        size >= bytes.size && bytes.indices.all { this[it] == bytes[it].toByte() }

    /** The XML declaration's encoding (read as Latin-1, which is enough for ASCII names), else UTF-8. */
    private fun declaredCharset(data: ByteArray): Charset {
        val head = String(data, 0, minOf(data.size, 1024), Charsets.ISO_8859_1).trimStart(::isXmlSpace)
        val name = DECLARED_ENCODING.find(head)?.groupValues?.get(1) ?: return Charsets.UTF_8
        return try {
            Charset.forName(name)
        } catch (_: IllegalCharsetNameException) {
            throw FeedReadException("not-xml", "unknown encoding $name")
        } catch (_: UnsupportedCharsetException) {
            throw FeedReadException("not-xml", "unknown encoding $name")
        }
    }

    /** Steps 4 and 5: refusals, then namespace-aware parsing into a tree. */
    fun parse(data: ByteArray): XmlElement {
        val text = decode(data)
        if (text.isEmpty()) throw FeedReadException("not-xml", "the document is empty")
        if (INTERNAL_SUBSET.containsMatchIn(text.take(4096))) {
            throw FeedReadException("not-xml", "a DOCTYPE with an internal subset is refused")
        }
        try {
            return build(text)
        } catch (error: XmlPullParserException) {
            throw FeedReadException("not-xml", error.message.orEmpty())
        } catch (error: IOException) {
            throw FeedReadException("not-xml", error.message.orEmpty())
        }
    }

    private fun build(text: String): XmlElement {
        // Namespace-aware; an external DOCTYPE is read but never fetched.
        val parser = Xml.newPullParser()
        parser.setInput(StringReader(text))
        val stack = ArrayDeque<XmlElement>()
        var root: XmlElement? = null
        while (true) {
            when (parser.next()) {
                XmlPullParser.START_TAG -> {
                    if (root != null && stack.isEmpty()) fail("content after the root element")
                    val element = XmlElement(parser.namespace.orEmpty(), parser.name, attributes(parser))
                    if (stack.isEmpty()) root = element else stack.last().children += element
                    stack.addLast(element)
                }

                XmlPullParser.END_TAG -> {
                    stack.removeLast()
                }

                XmlPullParser.TEXT -> {
                    val chars = parser.text.orEmpty()
                    if (chars.any(::forbidden)) fail("a reference to a forbidden character")
                    if (stack.isEmpty()) {
                        if (chars.any { !isXmlSpace(it) }) fail("text outside the root element")
                    } else {
                        stack.last().children += chars
                    }
                }

                XmlPullParser.END_DOCUMENT -> {
                    // Android's parser can reach the end of a cut-off document without an error.
                    if (stack.isNotEmpty()) fail("the document ends inside <${stack.last().name}>")
                    return root ?: fail("no root element")
                }
            }
        }
    }

    private fun attributes(parser: XmlPullParser): Map<String, String> {
        val seen = HashSet<Pair<String, String>>()
        val found = LinkedHashMap<String, String>()
        for (index in 0 until parser.attributeCount) {
            val namespace = parser.getAttributeNamespace(index).orEmpty()
            val name = parser.getAttributeName(index)
            if (!seen.add(namespace to name)) fail("duplicate attribute $name")
            val value = parser.getAttributeValue(index)
            if (value.any(::forbidden)) fail("a reference to a forbidden character")
            // XML attribute-value normalisation: tab, LF and CR become spaces.
            if (namespace.isEmpty()) {
                found[name] =
                    value.map { if (it == '\t' || it == '\n' || it == '\r') ' ' else it }.joinToString("")
            }
        }
        return found
    }

    private fun fail(message: String): Nothing = throw XmlPullParserException(message)
}
