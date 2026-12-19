package io.github.digster.sonic.core.sync.json

import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.CodingErrorAction

/** The bytes are not JSON the contract accepts (the "syntax" layer). */
class JsonSyntaxException(
    message: String,
) : Exception(message)

/**
 * A strict RFC 8259 reader for the Drive files (schema/README.md, "Reading a file").
 *
 * Refused, beyond the grammar itself: a byte-order mark, invalid UTF-8, duplicate
 * object keys, decimal numbers too large for a double (`1E400`), and lone
 * surrogate escapes. Library parsers differ on each of these, which is why the
 * contract has its own reader.
 */
object StrictJsonParser {
    private const val MAX_DEPTH = 512

    fun parse(bytes: ByteArray): JsonValue {
        if (bytes.size >= 3 && bytes[0] == 0xEF.toByte() && bytes[1] == 0xBB.toByte() && bytes[2] == 0xBF.toByte()) {
            throw JsonSyntaxException("the file starts with a byte-order mark")
        }
        val text =
            try {
                Charsets.UTF_8
                    .newDecoder()
                    .onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(bytes))
                    .toString()
            } catch (error: CharacterCodingException) {
                throw JsonSyntaxException("not UTF-8: ${error.message}")
            }
        return parse(text)
    }

    fun parse(text: String): JsonValue {
        val reader = Reader(text)
        reader.skipWhitespace()
        val value = reader.value(depth = 0)
        reader.skipWhitespace()
        if (!reader.atEnd) reader.fail("unexpected text after the value")
        return value
    }

    private class Reader(
        private val text: String,
    ) {
        private var position = 0

        val atEnd: Boolean get() = position >= text.length

        fun fail(message: String): Nothing = throw JsonSyntaxException("$message at character $position")

        fun skipWhitespace() {
            while (!atEnd && text[position].let { it == ' ' || it == '\t' || it == '\n' || it == '\r' }) position++
        }

        private fun peek(): Char = if (atEnd) fail("unexpected end of input") else text[position]

        private fun expect(char: Char) {
            if (peek() != char) fail("expected '$char'")
            position++
        }

        private fun literal(word: String) {
            if (!text.startsWith(word, position)) fail("unexpected character")
            position += word.length
        }

        fun value(depth: Int): JsonValue {
            if (depth > MAX_DEPTH) fail("nested too deeply")
            return when (peek()) {
                '{' -> obj(depth)
                '[' -> array(depth)
                '"' -> JsonString(string())
                't' -> JsonBool(true).also { literal("true") }
                'f' -> JsonBool(false).also { literal("false") }
                'n' -> JsonNull.also { literal("null") }
                else -> number()
            }
        }

        private fun obj(depth: Int): JsonObject {
            expect('{')
            val members = LinkedHashMap<String, JsonValue>()
            skipWhitespace()
            if (peek() == '}') {
                position++
                return JsonObject(members)
            }
            while (true) {
                skipWhitespace()
                if (peek() != '"') fail("expected a key")
                val key = string()
                if (key in members) fail("duplicate object key \"$key\"")
                skipWhitespace()
                expect(':')
                skipWhitespace()
                members[key] = value(depth + 1)
                skipWhitespace()
                when (peek()) {
                    ',' -> {
                        position++
                    }

                    '}' -> {
                        position++
                        return JsonObject(members)
                    }

                    else -> {
                        fail("expected ',' or '}'")
                    }
                }
            }
        }

        private fun array(depth: Int): JsonArray {
            expect('[')
            val items = ArrayList<JsonValue>()
            skipWhitespace()
            if (peek() == ']') {
                position++
                return JsonArray(items)
            }
            while (true) {
                skipWhitespace()
                items += value(depth + 1)
                skipWhitespace()
                when (peek()) {
                    ',' -> {
                        position++
                    }

                    ']' -> {
                        position++
                        return JsonArray(items)
                    }

                    else -> {
                        fail("expected ',' or ']'")
                    }
                }
            }
        }

        private fun hex4(): Int {
            if (position + 4 > text.length) fail("short \\u escape")
            var code = 0
            repeat(4) {
                val digit = Character.digit(text[position++], 16)
                if (digit < 0) fail("bad \\u escape")
                code = code * 16 + digit
            }
            return code
        }

        private fun string(): String {
            expect('"')
            val out = StringBuilder()
            while (true) {
                val char = peek()
                position++
                when {
                    char == '"' -> return out.toString()
                    char.code < 0x20 -> fail("unescaped control character in a string")
                    char != '\\' -> out.append(char)
                    else -> out.escape()
                }
            }
        }

        private fun StringBuilder.escape() {
            when (val kind = peek().also { position++ }) {
                '"', '\\', '/' -> {
                    append(kind)
                }

                'b' -> {
                    append('\b')
                }

                'f' -> {
                    append('\u000C')
                }

                'n' -> {
                    append('\n')
                }

                'r' -> {
                    append('\r')
                }

                't' -> {
                    append('\t')
                }

                'u' -> {
                    val code = hex4()
                    when (code) {
                        in 0xD800..0xDBFF -> {
                            // A high surrogate must be followed by an escaped low one.
                            if (!text.startsWith("\\u", position)) fail("lone surrogate")
                            position += 2
                            val low = hex4()
                            if (low !in 0xDC00..0xDFFF) fail("lone surrogate")
                            append(code.toChar()).append(low.toChar())
                        }

                        in 0xDC00..0xDFFF -> {
                            fail("lone surrogate")
                        }

                        else -> {
                            append(code.toChar())
                        }
                    }
                }

                else -> {
                    fail("bad escape")
                }
            }
        }

        private fun digits(): Int {
            val start = position
            while (!atEnd && text[position] in '0'..'9') position++
            return position - start
        }

        private fun number(): JsonNumber {
            val start = position
            if (peek() == '-') position++
            when {
                atEnd -> fail("unexpected end of input")
                text[position] == '0' -> position++
                text[position] in '1'..'9' -> digits()
                else -> fail("unexpected character")
            }
            var decimal = false
            if (!atEnd && text[position] == '.') {
                position++
                if (digits() == 0) fail("digits expected after '.'")
                decimal = true
            }
            if (!atEnd && (text[position] == 'e' || text[position] == 'E')) {
                position++
                if (!atEnd && (text[position] == '+' || text[position] == '-')) position++
                if (digits() == 0) fail("digits expected in the exponent")
                decimal = true
            }
            val number = JsonNumber.parsed(text.substring(start, position))
            if (decimal && !number.double.isFinite()) fail("number ${number.literal} is out of range for a double")
            return number
        }
    }
}
