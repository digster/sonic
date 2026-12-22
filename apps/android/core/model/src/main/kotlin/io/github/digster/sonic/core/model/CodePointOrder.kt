package io.github.digster.sonic.core.model

import java.util.Arrays

/**
 * Text by code point, as the shared rules order it. UTF-8 bytes have that order;
 * `String.compareTo` compares UTF-16 units, which puts an emoji before U+FF61.
 */
object CodePointOrder : Comparator<String> {
    override fun compare(
        a: String,
        b: String,
    ): Int = Arrays.compareUnsigned(a.toByteArray(), b.toByteArray())
}
