package io.github.digster.sonic.core.sync.json

/**
 * The canonical text of a JSON value (schema/README.md, "Canonical form"): two-space
 * indent, keys sorted by code point, RFC 8785 escapes and numbers, final newline.
 * Two devices holding the same data write the same bytes.
 */
object CanonicalJson {
    /** Strings ordered by Unicode code point, which is UTF-8 byte order. Kotlin's
     *  own String order compares UTF-16 units and would put U+1F600 before U+FF61. */
    val codePointOrder: Comparator<String> =
        Comparator { a, b ->
            var i = 0
            var j = 0
            while (i < a.length && j < b.length) {
                val ca = a.codePointAt(i)
                val cb = b.codePointAt(j)
                if (ca != cb) return@Comparator ca.compareTo(cb)
                i += Character.charCount(ca)
                j += Character.charCount(cb)
            }
            (a.length - i).compareTo(b.length - j)
        }

    fun write(value: JsonValue): String = StringBuilder().apply { value(value, "") }.append('\n').toString()

    fun number(number: JsonNumber): String {
        val exact = number.exactInteger
        if (exact != null && exact.bitLength() <= 53) return exact.toString() // "-0" becomes "0"
        require(number.isExactDouble) { "integer ${number.literal} is not exactly representable as a double" }
        return EcmaNumber.format(number.double)
    }

    fun quote(text: String): String = StringBuilder().apply { string(text) }.toString()

    private fun StringBuilder.string(text: String) {
        append('"')
        var index = 0
        while (index < text.length) {
            val char = text[index]
            when {
                char == '"' -> {
                    append("\\\"")
                }

                char == '\\' -> {
                    append("\\\\")
                }

                char == '\b' -> {
                    append("\\b")
                }

                char == '\u000C' -> {
                    append("\\f")
                }

                char == '\n' -> {
                    append("\\n")
                }

                char == '\r' -> {
                    append("\\r")
                }

                char == '\t' -> {
                    append("\\t")
                }

                char.code < 0x20 -> {
                    append("\\u").append(char.code.toString(16).padStart(4, '0'))
                }

                Character.isHighSurrogate(
                    char,
                ) && index + 1 < text.length && Character.isLowSurrogate(text[index + 1]) -> {
                    append(char).append(text[index + 1])
                    index++
                }

                Character.isSurrogate(char) -> {
                    throw IllegalArgumentException("lone surrogate in a string")
                }

                else -> {
                    append(char)
                }
            }
            index++
        }
        append('"')
    }

    private fun StringBuilder.value(
        value: JsonValue,
        indent: String,
    ) {
        when (value) {
            JsonNull -> {
                append("null")
            }

            is JsonBool -> {
                append(value.value)
            }

            is JsonNumber -> {
                append(number(value))
            }

            is JsonString -> {
                string(value.value)
            }

            is JsonArray -> {
                if (value.items.isEmpty()) {
                    append("[]")
                    return
                }
                val inner = "$indent  "
                append("[\n")
                value.items.forEachIndexed { i, item ->
                    append(inner)
                    value(item, inner)
                    append(if (i < value.items.size - 1) ",\n" else "\n")
                }
                append(indent).append(']')
            }

            is JsonObject -> {
                if (value.members.isEmpty()) {
                    append("{}")
                    return
                }
                val inner = "$indent  "
                val keys = value.members.keys.sortedWith(codePointOrder)
                append("{\n")
                keys.forEachIndexed { i, key ->
                    append(inner)
                    string(key)
                    append(": ")
                    value(value.members.getValue(key), inner)
                    append(if (i < keys.size - 1) ",\n" else "\n")
                }
                append(indent).append('}')
            }
        }
    }
}
