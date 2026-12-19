package io.github.digster.sonic.core.sync

import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.JsonSyntaxException
import io.github.digster.sonic.core.sync.json.JsonValue
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import java.time.ZoneOffset

enum class Outcome { VALID, INVALID, NEWER }

/** Which check rejected a file; the validity fixtures name it, so both apps agree. */
enum class Layer { SYNTAX, SCHEMA, RULES }

data class ValidationResult(
    val outcome: Outcome,
    val layer: Layer? = null,
    val errors: List<String> = emptyList(),
    val document: JsonObject? = null,
    /** Null when not checked; otherwise whether the bytes were already canonical. */
    val canonical: Boolean? = null,
)

/**
 * Reading a Drive file, in the order schema/README.md gives ("Reading a file"):
 * syntax, envelope (newer files stop here), schema, then the rules a schema
 * cannot express. Mirrors `tools/src/sonic_tools/validate.py`.
 */
object Validator {
    /** The highest schemaVersion this app understands. */
    const val SUPPORTED_SCHEMA_VERSION = 1

    fun validate(
        kind: Kind,
        bytes: ByteArray,
        fileYear: Int? = null,
        checkCanonical: Boolean = false,
    ): ValidationResult {
        val value =
            try {
                StrictJsonParser.parse(bytes)
            } catch (error: JsonSyntaxException) {
                return ValidationResult(Outcome.INVALID, Layer.SYNTAX, listOf(error.message.orEmpty()))
            }
        val result = validate(kind, value, fileYear)
        if (!checkCanonical || result.outcome != Outcome.VALID) return result
        val canonical = Normalise.write(kind, result.document!!).toByteArray(Charsets.UTF_8).contentEquals(bytes)
        return result.copy(
            canonical = canonical,
            errors = if (canonical) result.errors else listOf("not in canonical form"),
        )
    }

    fun validate(
        kind: Kind,
        value: JsonValue,
        fileYear: Int? = null,
    ): ValidationResult {
        val envelope = errors { Schemas.envelope.check(value, "", it) }
        if (envelope.isNotEmpty()) return ValidationResult(Outcome.INVALID, Layer.SCHEMA, envelope)
        val document = value as JsonObject
        if ((document["schemaVersion"] as JsonNumber).compareTo(SUPPORTED_SCHEMA_VERSION.toDouble()) > 0) {
            return ValidationResult(Outcome.NEWER, errors = listOf("schemaVersion is newer than this app"))
        }
        val schema = errors { Schemas.of(kind).check(document, "", it) }
        if (schema.isNotEmpty()) return ValidationResult(Outcome.INVALID, Layer.SCHEMA, schema)
        val rules = Rules.check(kind, document, fileYear)
        if (rules.isNotEmpty()) return ValidationResult(Outcome.INVALID, Layer.RULES, rules)
        return ValidationResult(Outcome.VALID, document = document)
    }

    private fun errors(block: (MutableList<String>) -> Unit): List<String> = mutableListOf<String>().also(block)
}

/** The checks a JSON Schema cannot express. Assumes the document passed its schema. */
internal object Rules {
    fun check(
        kind: Kind,
        document: JsonObject,
        fileYear: Int?,
    ): List<String> {
        // Values first: the other checks rely on timestamps that parse.
        val values = inexactNumbers(document, "") + badTimestamps(kind, document)
        if (values.isNotEmpty()) return values
        val errors = keyErrors(kind, document).toMutableList()
        if (kind == Kind.PLAYLISTS) errors += playlistErrors(document)
        if (kind == Kind.HISTORY) errors += historyErrors(document, fileYear)
        return errors
    }

    private fun inexactNumbers(
        value: JsonValue,
        path: String,
    ): List<String> =
        when (value) {
            is JsonNumber -> {
                if (value.isExactDouble) {
                    emptyList()
                } else {
                    listOf(
                        "${path.ifEmpty { "(root)" }}: not exactly a double",
                    )
                }
            }

            is JsonArray -> {
                value.items.flatMapIndexed { i, item -> inexactNumbers(item, "$path/$i") }
            }

            is JsonObject -> {
                value.members.flatMap { (name, item) -> inexactNumbers(item, "$path/$name") }
            }

            else -> {
                emptyList()
            }
        }

    private fun badTimestamps(
        kind: Kind,
        document: JsonObject,
    ): List<String> {
        val found = mutableListOf("updatedAt" to document.string("updatedAt"))
        document.array(kind.records).orEmpty().forEachIndexed { index, record ->
            record as JsonObject
            kind.recordTimestamps.sorted().filter { it in record.members }.forEach {
                found += "${kind.records}/$index/$it" to record.string(it)
            }
            if (kind == Kind.PLAYLISTS) {
                record.array("items").orEmpty().forEachIndexed { itemIndex, item ->
                    (item as JsonObject).string("publishedAt")?.let {
                        found += "${kind.records}/$index/items/$itemIndex/publishedAt" to it
                    }
                }
            }
        }
        kind.removed?.let { name ->
            document.array(name).orEmpty().forEachIndexed { index, marker ->
                found += "$name/$index/removedAt" to (marker as JsonObject).string("removedAt")
            }
        }
        return found.mapNotNull { (path, text) ->
            if (text != null && runCatching { Timestamps.parse(text) }.isSuccess) null else "$path: not a real moment"
        }
    }

    private fun <T> duplicates(keys: List<T>): List<T> =
        keys
            .groupingBy {
                it
            }.eachCount()
            .filterValues { it > 1 }
            .keys
            .toList()

    private fun keyErrors(
        kind: Kind,
        document: JsonObject,
    ): List<String> {
        val recordKeys = document.array(kind.records).orEmpty().map { kind.key(it as JsonObject)!! }
        val errors = duplicates(recordKeys).map { "${kind.records}: key $it appears more than once" }.toMutableList()
        kind.removed?.let { name ->
            val markerKeys = document.array(name).orEmpty().map { kind.key(it as JsonObject)!! }
            errors += duplicates(markerKeys).map { "$name: key $it appears more than once" }
            errors += recordKeys.toSet().intersect(markerKeys.toSet()).map { "key $it is both live and removed" }
        }
        return errors
    }

    private fun playlistErrors(document: JsonObject): List<String> =
        document.array("playlists").orEmpty().flatMap { playlist ->
            playlist as JsonObject
            val keys = playlist.array("items").orEmpty().map { item -> Kind.SAVED.key(item as JsonObject)!! }
            duplicates(keys).map { "playlist ${playlist.string("id")}: episode $it appears twice" }
        }

    private fun historyErrors(
        document: JsonObject,
        fileYear: Int?,
    ): List<String> {
        val year = (document["year"] as JsonNumber).double.toInt()
        val errors = mutableListOf<String>()
        if (fileYear != null && fileYear != year) errors += "year is $year but the file name says $fileYear"
        document.array("entries").orEmpty().forEach { entry ->
            entry as JsonObject
            val started = Timestamps.parse((entry["startedAt"] as JsonString).value).atZone(ZoneOffset.UTC).year
            if (started != year) errors += "entry ${entry.string("id")} started in $started, not $year"
        }
        return errors
    }
}
