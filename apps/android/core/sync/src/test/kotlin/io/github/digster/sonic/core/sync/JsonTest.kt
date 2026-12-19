package io.github.digster.sonic.core.sync

import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.EcmaNumber
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.JsonSyntaxException
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** The JSON layer, with the same vectors as tools/tests/test_canonical.py. */
class JsonTest {
    @Test
    fun `numbers are written as ECMAScript writes them`() {
        val vectors =
            mapOf(
                0.0 to "0",
                -0.0 to "0",
                2.0 to "2",
                1.2 to "1.2",
                0.1 + 0.2 to "0.30000000000000004",
                1e21 to "1e+21",
                1e20 to "100000000000000000000",
                1e-7 to "1e-7",
                1e-6 to "0.000001",
                -1.5e-10 to "-1.5e-10",
                5e-324 to "5e-324",
                1.7976931348623157e308 to "1.7976931348623157e+308",
                123456789.125 to "123456789.125",
                9007199254740992.0 to "9007199254740992",
            )
        vectors.forEach { (value, text) -> assertEquals("$value", text, EcmaNumber.format(value)) }
    }

    @Test
    fun `shortest digits round-trip for many doubles`() {
        val random = java.util.Random(42)
        repeat(20_000) {
            val value = java.lang.Double.longBitsToDouble(random.nextLong())
            if (!value.isFinite()) return@repeat
            val text = EcmaNumber.format(value)
            assertEquals(text, if (value == 0.0) 0.0 else value, text.toDouble(), 0.0)
        }
    }

    @Test
    fun `integer literals are written exactly or as their double`() {
        fun canonical(literal: String) = CanonicalJson.number(StrictJsonParser.parse(literal) as JsonNumber)
        assertEquals("9007199254740991", canonical("9007199254740991"))
        assertEquals("0", canonical("-0"))
        assertEquals("1e+21", canonical("1000000000000000000000"))
        assertThrows(IllegalArgumentException::class.java) { canonical("9007199254740993") }
    }

    @Test
    fun `strings are escaped as RFC 8785 says`() {
        assertEquals("\"a\\\"b\\\\c/d\\u0001\u007f\u2028é🎧\"", CanonicalJson.quote("a\"b\\c/d\u0001\u007f\u2028é🎧"))
    }

    @Test
    fun `keys sort by code point, not by UTF-16 unit`() {
        val keys = listOf("😀", "｡", "é", "a", "Z", "e\u0301")
        assertEquals(listOf("Z", "a", "e\u0301", "é", "｡", "😀"), keys.sortedWith(CanonicalJson.codePointOrder))
    }

    @Test
    fun `the reader refuses what the contract refuses`() {
        val refused =
            listOf(
                "\uFEFF{}",
                "{\"a\": 1, \"a\": 2}",
                "[NaN]",
                "[Infinity]",
                "[1E400]",
                "[\"\\ud800\"]",
                "[\"\\udc00\\ud800\"]",
                "{\"\\ud800\": 1}",
                "[01]",
                "[1.]",
                "[.5]",
                "[1,]",
                "[\"a\u0001\"]",
                "[\"\\x\"]",
                "",
                "  ",
                "{} {}",
                "[true",
            )
        refused.forEach { text ->
            assertThrows(text, JsonSyntaxException::class.java) { StrictJsonParser.parse(text.toByteArray()) }
        }
        assertThrows(JsonSyntaxException::class.java) {
            StrictJsonParser.parse(byteArrayOf('"'.code.toByte(), 0xC3.toByte(), '"'.code.toByte()))
        }
    }

    @Test
    fun `the reader accepts surrogate pairs, huge integer literals and underflow`() {
        assertEquals(JsonString("🎧"), StrictJsonParser.parse("\"\\ud83c\\udfa7\""))
        val huge = StrictJsonParser.parse("1" + "0".repeat(400)) as JsonNumber
        assertTrue(huge.isInteger)
        assertFalse(huge.isExactDouble) // the rules layer refuses it, not the syntax layer
        assertEquals(0.0, (StrictJsonParser.parse("1e-400") as JsonNumber).double, 0.0)
    }

    @Test
    fun `integers in the JSON Schema sense`() {
        assertTrue((StrictJsonParser.parse("1.0") as JsonNumber).isInteger)
        assertTrue((StrictJsonParser.parse("1e2") as JsonNumber).isInteger)
        assertFalse((StrictJsonParser.parse("12.5") as JsonNumber).isInteger)
    }
}
