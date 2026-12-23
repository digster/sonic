package io.github.digster.sonic.core.model

import java.text.Normalizer

/**
 * What was typed to search the library: words that must all be found in an
 * item, whatever their order, case or accents. The rule and its cases are
 * shared with the Mac (fixtures/library-search).
 */
class SearchTerms private constructor(
    private val words: List<String>,
) {
    /** Nothing to search for: everything matches. */
    val isEmpty: Boolean get() = words.isEmpty()

    /** How many characters the words come to. */
    internal val length: Int get() = words.sumOf { it.codePointCount(0, it.length) }

    /** Whether every word is somewhere in one of [fields] (null for one that is missing). */
    fun matches(vararg fields: String?): Boolean = isEmpty || matches(*Array(fields.size) { SearchText(fields[it]) })

    /** The same, for text that is searched again and again. */
    fun matches(vararg fields: SearchText): Boolean = words.all { word -> fields.any { word in it.folded } }

    /** Whether any word at all is in [field]. */
    internal fun touches(field: SearchText): Boolean = words.any { it in field.folded }

    companion object {
        fun of(query: String): SearchTerms = SearchTerms(words(query))

        /** How [text] reads once folded: equal for two names that differ in case, accents or dashes alone. */
        internal fun reading(text: String): String = words(text).joinToString(" ")

        private fun words(text: String): List<String> =
            fold(text).splitToSequence(*WHITE_SPACE).filter { it.isNotEmpty() }.toList()

        private val WHITE_SPACE = (Char.MIN_VALUE..Char.MAX_VALUE).filter(Text::isWhiteSpace).toCharArray()

        /** Text as it is compared: without marks, case and apostrophes, dashes as spaces. */
        internal fun fold(text: String): String {
            val decomposed = Normalizer.normalize(text, Normalizer.Form.NFD)
            val out = StringBuilder(decomposed.length)
            // By code point: some marks lie outside the Basic Multilingual Plane.
            decomposed.codePoints().forEach { code ->
                when {
                    Character.getType(code) == Character.NON_SPACING_MARK.toInt() -> {}

                    code in APOSTROPHES -> {}

                    code == 0x2D || code in 0x2010..0x2015 || code == 0x2212 -> {
                        out.append(' ')
                    }

                    else -> {
                        out.appendCodePoint(code)
                    }
                }
            }
            // Lowered as a whole, a capital sigma at a word's end becomes the final form.
            return out.toString().lowercase().replace('ς', 'σ')
        }

        private val APOSTROPHES = setOf(0x27, 0x60, 0x2018, 0x2019, 0x02BC)
    }
}

/**
 * Text to be searched, folded once. Folding takes far longer than looking for a
 * word, so what is searched with every keystroke is kept this way. Several fields
 * are kept on lines of their own: words hold no white space, so none is found
 * across two of them.
 */
class SearchText(
    vararg fields: String?,
) {
    internal val folded: String = fields.filterNotNull().joinToString("\n", transform = SearchTerms::fold)
}
