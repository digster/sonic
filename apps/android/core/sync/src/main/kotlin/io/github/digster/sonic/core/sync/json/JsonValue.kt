package io.github.digster.sonic.core.sync.json

import java.math.BigDecimal
import java.math.BigInteger

/**
 * A JSON value as the Drive contract reads it (schema/README.md). Objects keep
 * their members in the order read; the canonical writer sorts them.
 */
sealed interface JsonValue

data object JsonNull : JsonValue

data class JsonBool(
    val value: Boolean,
) : JsonValue

data class JsonString(
    val value: String,
) : JsonValue

data class JsonArray(
    val items: List<JsonValue>,
) : JsonValue

data class JsonObject(
    val members: Map<String, JsonValue>,
) : JsonValue {
    operator fun get(name: String): JsonValue? = members[name]

    /** The member as a string, or null if it is absent or not a string. */
    fun string(name: String): String? = (members[name] as? JsonString)?.value

    fun array(name: String): List<JsonValue>? = (members[name] as? JsonArray)?.items

    fun with(
        name: String,
        value: JsonValue,
    ): JsonObject = JsonObject(LinkedHashMap(members).apply { put(name, value) })

    fun without(names: Set<String>): JsonObject = JsonObject(members.filterKeys { it !in names })
}

/**
 * A number, kept as its literal so nothing is lost before the contract's rules
 * apply. As in RFC 8785, the value every platform agrees on is the IEEE 754
 * double ([double]); an integer literal is also kept exactly ([exactInteger]),
 * because the contract refuses one that no double holds exactly.
 */
class JsonNumber private constructor(
    val literal: String,
) : JsonValue {
    /** True when the literal has no fraction and no exponent. */
    val isIntegerLiteral: Boolean = literal.none { it == '.' || it == 'e' || it == 'E' }

    val double: Double = literal.toDouble()

    /** The exact value of an integer literal; null for other literals. */
    val exactInteger: BigInteger? = if (isIntegerLiteral) BigInteger(literal) else null

    /** JSON Schema's "integer": any number whose value has no fractional part. */
    val isInteger: Boolean
        get() = isIntegerLiteral || (double.isFinite() && double == Math.floor(double))

    /** Whether every platform reads this number as the same value. */
    val isExactDouble: Boolean
        get() {
            val exact = exactInteger ?: return true // a decimal literal is read as its rounded double
            return double.isFinite() && BigDecimal(double).compareTo(BigDecimal(exact)) == 0
        }

    /** Compares with a schema bound: integer literals exactly, others as doubles. */
    fun compareTo(bound: Double): Int {
        val exact = exactInteger
        return if (exact != null) BigDecimal(exact).compareTo(BigDecimal(bound)) else double.compareTo(bound)
    }

    // Two numbers are equal when every platform reads the same value.
    override fun equals(other: Any?): Boolean =
        other is JsonNumber &&
            (
                if (exactInteger != null && other.exactInteger != null) {
                    exactInteger == other.exactInteger
                } else {
                    double == other.double
                }
            )

    override fun hashCode(): Int = if (double == 0.0) 0 else double.hashCode()

    override fun toString(): String = literal

    companion object {
        fun of(value: Long): JsonNumber = JsonNumber(value.toString())

        fun of(value: Int): JsonNumber = JsonNumber(value.toString())

        /** A double, written in its canonical (ECMAScript) form. */
        fun of(value: Double): JsonNumber = JsonNumber(EcmaNumber.format(value))

        /** A literal the parser has already checked against the JSON grammar. */
        internal fun parsed(literal: String): JsonNumber = JsonNumber(literal)
    }
}
