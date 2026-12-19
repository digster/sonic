package io.github.digster.sonic.core.sync.json

import java.math.BigDecimal
import java.math.MathContext
import java.math.RoundingMode

/**
 * Doubles written as ECMAScript's `Number.prototype.toString` writes them, which is
 * the number form of RFC 8785 and of the canonical writer.
 *
 * The digits are the shortest that read back to the same double; among equally
 * short ones, the closest to the exact binary value, then the even one. The
 * platform's `Double.toString` is not used, because before JDK 19 (and so on
 * Android) it does not always give the shortest digits.
 */
object EcmaNumber {
    private const val MAX_PLAIN_EXPONENT = 21
    private const val MIN_PLAIN_EXPONENT = -6

    fun format(value: Double): String {
        require(value.isFinite()) { "NaN and infinities cannot be written as JSON" }
        if (value == 0.0) return "0" // also -0.0
        val (digits, pointPosition) = shortestDigits(Math.abs(value))
        val text = layout(digits, pointPosition)
        return if (value < 0) "-$text" else text
    }

    /**
     * The shortest decimal digits (without trailing zeros) that read back as [value],
     * and n, the position of the decimal point: value = 0.d1d2…dk × 10^n.
     */
    private fun shortestDigits(value: Double): Pair<String, Int> {
        val exact = BigDecimal(value)
        for (precision in 1..17) {
            val context = { mode: RoundingMode -> MathContext(precision, mode) }
            val candidates =
                listOf(exact.round(context(RoundingMode.FLOOR)), exact.round(context(RoundingMode.CEILING)))
                    .distinct()
                    .filter { it.toString().toDouble() == value }
            if (candidates.isEmpty()) continue
            val best =
                candidates.minWith(
                    compareBy<BigDecimal> { it.subtract(exact).abs() }
                        .thenBy { it.stripTrailingZeros().unscaledValue().testBit(0) }, // even first
                )
            val stripped = best.stripTrailingZeros()
            val digits = stripped.unscaledValue().toString()
            // stripped = digits × 10^(-scale), so the point sits at digits.length - scale.
            return digits to digits.length - stripped.scale()
        }
        error("no round-trip digits for $value") // unreachable: 17 digits always round-trip
    }

    private fun layout(
        digits: String,
        n: Int,
    ): String {
        val k = digits.length
        return when {
            n in k..MAX_PLAIN_EXPONENT -> {
                digits + "0".repeat(n - k)
            }

            n in 1..MAX_PLAIN_EXPONENT -> {
                digits.substring(0, n) + "." + digits.substring(n)
            }

            n in (MIN_PLAIN_EXPONENT + 1)..0 -> {
                "0." + "0".repeat(-n) + digits
            }

            else -> {
                val exponent = n - 1
                val mantissa = if (k == 1) digits else digits[0] + "." + digits.substring(1)
                mantissa + "e" + (if (exponent >= 0) "+" else "-") + Math.abs(exponent)
            }
        }
    }
}
