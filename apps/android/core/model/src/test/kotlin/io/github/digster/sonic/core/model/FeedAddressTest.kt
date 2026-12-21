package io.github.digster.sonic.core.model

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class FeedAddressTest {
    @Test
    fun `typed addresses are read as every platform reads them`() {
        val cases =
            mapOf(
                " example.com/rss " to "https://example.com/rss",
                "feed://example.com/rss" to "https://example.com/rss",
                "FEED://example.com/rss" to "https://example.com/rss",
                "feed:http://example.com/rss" to "http://example.com/rss",
                "itpc://example.com/rss" to "https://example.com/rss",
                "pcast://example.com/rss" to "https://example.com/rss",
                "podcast://example.com/rss" to "https://example.com/rss",
                "HTTPS://RSS.example.com/Feed" to "HTTPS://RSS.example.com/Feed",
                "\u00A0http://example.com/rss\u3000" to "http://example.com/rss",
            )
        cases.forEach { (input, expected) -> assertEquals(input, expected, FeedAddress.normalise(input)) }
    }

    @Test
    fun `what is not a web address is refused`() {
        listOf("ftp://example.com/rss", "two words", "   ", "", "https://a\u0085b").forEach {
            assertNull(it, FeedAddress.normalise(it))
        }
    }

    @Test
    fun `white space is Unicode's White_Space property`() {
        // U+001C is white space to Kotlin's trim() but not to Unicode; U+0085 is the other way round.
        assertEquals("\u001CA\u001C", "\u001CA\u001C".trimWhiteSpace())
        assertEquals("A", "\u0085A\u2003".trimWhiteSpace())
        assertEquals("a b", " a \u3000\n b ".collapseWhiteSpace())
        assertEquals("a\u200Bb", "a\u200Bb".collapseWhiteSpace()) // zero width space is not White_Space
        assertTrue("a\u00A0b".hasWhiteSpace())
        assertFalse("a\u001Cb".hasWhiteSpace())
    }

    @Test
    fun `ASCII case only`() {
        assertEquals("spotify.app.lin\u212A", "SPOTIFY.app.lin\u212A".asciiLowercase()) // the Kelvin sign stays
        assertTrue("HTTPS://x".startsWithAsciiIgnoringCase("https://"))
        assertFalse("ht".startsWithAsciiIgnoringCase("https://"))
        assertFalse("\u212Aey".startsWithAsciiIgnoringCase("key"))
    }
}
