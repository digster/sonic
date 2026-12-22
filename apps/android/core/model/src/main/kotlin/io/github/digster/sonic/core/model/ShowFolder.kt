package io.github.digster.sonic.core.model

import java.util.Arrays

/**
 * The names of the folders shows are kept in. A folder is no record of its
 * own, only a name its shows carry; the rule and its cases are shared with the
 * Mac (fixtures/show-folders).
 */
object ShowFolder {
    /** The contract's limit, in code points. */
    const val MAX_LENGTH = 200

    /** [typed] as a folder's name, or null when it is none: blank, or too long. */
    fun clean(typed: String): String? =
        typed.collapseWhiteSpace().takeIf { it.codePointCount(0, it.length) in 1..MAX_LENGTH }

    /**
     * The folder [typed] means: the one of [existing] it reads as, whatever its
     * case and accents, else a new one by that name. Null when it is no name.
     */
    fun named(
        typed: String,
        existing: Collection<String>,
    ): String? {
        val name = clean(typed) ?: return null
        if (name in existing) return name
        val reading = SearchTerms.reading(name)
        if (reading.isEmpty()) return name
        return existing.filter { SearchTerms.reading(it) == reading }.minWithOrNull(byCodePoint) ?: name
    }

    /** Code point order, which UTF-8 bytes have and UTF-16 units (`String.compareTo`) do not. */
    private val byCodePoint =
        Comparator<String> { a, b -> Arrays.compareUnsigned(a.toByteArray(), b.toByteArray()) }
}
