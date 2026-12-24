package io.github.digster.sonic.core.sync

import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonBool
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.JsonValue

/**
 * The JSON Schemas of schema/ as Kotlin values: the "schema" layer of validation.
 *
 * Each shape mirrors one definition in schema/\*.schema.json; keep them in step.
 * The semantics are JSON Schema's: unknown properties are allowed; "integer"
 * means a number with no fractional part; a pattern must match the whole string
 * (ECMA-262 `$`); lengths count code points.
 */
internal sealed interface Shape {
    /** Appends a message for every way [value] at [path] breaks the shape. */
    fun check(
        value: JsonValue,
        path: String,
        errors: MutableList<String>,
    )
}

internal class StringShape(
    pattern: String? = null,
    private val minLength: Int? = null,
    private val maxLength: Int? = null,
) : Shape {
    // The schema's patterns are anchored with ^ and $; matchEntire gives ECMA-262's whole-string reading.
    private val regex = pattern?.removePrefix("^")?.removeSuffix("$")?.let(::Regex)

    override fun check(
        value: JsonValue,
        path: String,
        errors: MutableList<String>,
    ) {
        if (value !is JsonString) return errors.plusAssign("$path: not a string")
        val length = value.value.codePointCount(0, value.value.length)
        if (minLength != null && length < minLength) errors += "$path: shorter than $minLength"
        if (maxLength != null && length > maxLength) errors += "$path: longer than $maxLength"
        if (regex != null && regex.matchEntire(value.value) == null) errors += "$path: does not match its pattern"
    }
}

internal class NumberShape(
    private val integer: Boolean,
    private val minimum: Double? = null,
    private val maximum: Double? = null,
) : Shape {
    override fun check(
        value: JsonValue,
        path: String,
        errors: MutableList<String>,
    ) {
        if (value !is JsonNumber || (integer && !value.isInteger)) {
            return errors.plusAssign("$path: not ${if (integer) "an integer" else "a number"}")
        }
        if (minimum != null && value.compareTo(minimum) < 0) errors += "$path: below $minimum"
        if (maximum != null && value.compareTo(maximum) > 0) errors += "$path: above $maximum"
    }
}

internal object BooleanShape : Shape {
    override fun check(
        value: JsonValue,
        path: String,
        errors: MutableList<String>,
    ) {
        if (value !is JsonBool) errors += "$path: not a boolean"
    }
}

/** An enum of strings. */
internal class EnumShape(
    private val allowed: Set<String>,
) : Shape {
    override fun check(
        value: JsonValue,
        path: String,
        errors: MutableList<String>,
    ) {
        if (value !is JsonString || value.value !in allowed) errors += "$path: not one of $allowed"
    }
}

/** A numeric const (schemaVersion: 1). As in JSON Schema, 1.0 equals 1 and true does not. */
internal class ConstNumberShape(
    private val expected: Double,
) : Shape {
    override fun check(
        value: JsonValue,
        path: String,
        errors: MutableList<String>,
    ) {
        if (value !is JsonNumber || value.compareTo(expected) != 0) errors += "$path: must be ${expected.toLong()}"
    }
}

internal class ArrayShape(
    private val items: Shape,
) : Shape {
    override fun check(
        value: JsonValue,
        path: String,
        errors: MutableList<String>,
    ) {
        if (value !is JsonArray) return errors.plusAssign("$path: not an array")
        value.items.forEachIndexed { index, item -> items.check(item, "$path/$index", errors) }
    }
}

/** An object; `allOf` in the schemas is flattened with [plus], which is equivalent here. */
internal class ObjectShape(
    val required: Set<String> = emptySet(),
    val properties: Map<String, Shape> = emptyMap(),
) : Shape {
    operator fun plus(other: ObjectShape) = ObjectShape(required + other.required, properties + other.properties)

    override fun check(
        value: JsonValue,
        path: String,
        errors: MutableList<String>,
    ) {
        if (value !is JsonObject) return errors.plusAssign("${path.ifEmpty { "(root)" }}: not an object")
        required.filter { it !in value.members }.forEach { errors += "${path.ifEmpty { "(root)" }}: '$it' is required" }
        properties.forEach { (name, shape) ->
            value[name]?.let { shape.check(it, "$path/$name".removePrefix("/"), errors) }
        }
    }
}

/** The definitions of schema/common.schema.json and the eight file schemas. */
internal object Schemas {
    private val uuid = StringShape("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
    private val timestamp =
        StringShape("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})$")
    private val httpUrl = StringShape("^[Hh][Tt][Tt][Pp][Ss]?://[^ \\t\\r\\n]+$", maxLength = 4096)
    private val generatedBy = StringShape("^[a-z0-9][a-z0-9.-]*/[0-9A-Za-z.+-]+$")
    private val seconds = NumberShape(integer = true, minimum = 0.0)
    private val text = StringShape()

    private val episodeCache =
        ObjectShape(
            properties =
                mapOf(
                    "title" to text,
                    "podcastTitle" to text,
                    "feedUrl" to httpUrl,
                    "enclosureUrl" to httpUrl,
                    "publishedAt" to timestamp,
                    "durationSec" to seconds,
                ),
        )
    private val episodeKey =
        ObjectShape(
            required = setOf("podcastId", "episodeGuid"),
            properties = mapOf("podcastId" to uuid, "episodeGuid" to StringShape(minLength = 1, maxLength = 4096)),
        )
    private val idRemoval = ObjectShape(setOf("id", "removedAt"), mapOf("id" to uuid, "removedAt" to timestamp))
    private val episodeRemoval = episodeKey + ObjectShape(setOf("removedAt"), mapOf("removedAt" to timestamp))

    /** The envelope: what any version satisfies (envelope.schema.json). */
    val envelope =
        ObjectShape(
            setOf("schemaVersion"),
            mapOf("schemaVersion" to NumberShape(integer = true, minimum = 1.0)),
        )

    private val header =
        ObjectShape(
            required = setOf("schemaVersion", "updatedAt", "generatedBy"),
            properties =
                mapOf(
                    "schemaVersion" to ConstNumberShape(1.0),
                    "updatedAt" to timestamp,
                    "generatedBy" to generatedBy,
                ),
        )

    private val settings =
        ObjectShape(
            properties =
                mapOf(
                    "playbackSpeed" to NumberShape(integer = false, minimum = 0.5, maximum = 3.0),
                    "skipIntroSec" to NumberShape(integer = true, minimum = 0.0, maximum = 600.0),
                    "skipOutroSec" to NumberShape(integer = true, minimum = 0.0, maximum = 600.0),
                    "skipChapters" to ArrayShape(StringShape(minLength = 1, maxLength = 200)),
                    "autoDownload" to EnumShape(setOf("off", "latest", "all")),
                    "notifyNewEpisodes" to BooleanShape,
                ),
        )
    private val podcast =
        ObjectShape(
            required = setOf("id", "feedUrl", "changedAt"),
            properties =
                mapOf(
                    "id" to uuid,
                    "feedUrl" to httpUrl,
                    "changedAt" to timestamp,
                    "subscribedAt" to timestamp,
                    "title" to text,
                    "author" to text,
                    "artworkUrl" to httpUrl,
                    "ids" to
                        ObjectShape(
                            properties =
                                mapOf(
                                    "itunes" to NumberShape(integer = true, minimum = 1.0),
                                    "podcastIndex" to NumberShape(integer = true, minimum = 1.0),
                                    "spotify" to StringShape("^[0-9A-Za-z]{22}$"),
                                ),
                        ),
                    "folder" to StringShape(minLength = 1, maxLength = 200),
                    "settings" to settings,
                ),
        )
    private val savedEpisode =
        episodeKey + episodeCache +
            ObjectShape(setOf("changedAt"), mapOf("changedAt" to timestamp, "savedAt" to timestamp))
    private val episodeProgress =
        episodeKey +
            ObjectShape(
                setOf("changedAt", "positionSec", "played"),
                mapOf(
                    "changedAt" to timestamp,
                    "positionSec" to seconds,
                    "durationSec" to seconds,
                    "played" to BooleanShape,
                ),
            )
    private val historyEntry =
        episodeKey +
            ObjectShape(
                setOf("id", "startedAt", "listenedSec"),
                mapOf(
                    "id" to uuid,
                    "startedAt" to timestamp,
                    "listenedSec" to seconds,
                    "completed" to BooleanShape,
                    "device" to EnumShape(setOf("android", "mac", "ios", "web")),
                ),
            )
    private val playlist =
        ObjectShape(
            required = setOf("id", "name", "changedAt", "items"),
            properties =
                mapOf(
                    "id" to uuid,
                    "name" to StringShape(minLength = 1, maxLength = 200),
                    "changedAt" to timestamp,
                    "createdAt" to timestamp,
                    "source" to StringShape("^[a-z0-9-]+$"),
                    "items" to ArrayShape(episodeKey + episodeCache),
                ),
        )

    private val bookmark =
        episodeKey + episodeCache +
            ObjectShape(
                setOf("id", "positionSec", "changedAt"),
                mapOf(
                    "id" to uuid,
                    "positionSec" to seconds,
                    "note" to StringShape(minLength = 1, maxLength = 10_000),
                    "changedAt" to timestamp,
                    "createdAt" to timestamp,
                ),
            )

    private val audioLength = NumberShape(integer = true, minimum = 1.0)
    private val place = NumberShape(integer = true, minimum = 0.0)
    private val digest =
        episodeKey +
            ObjectShape(
                setOf("changedAt", "audioMs", "chapters", "ads"),
                mapOf(
                    "changedAt" to timestamp,
                    "audioMs" to audioLength,
                    "summary" to StringShape(minLength = 1, maxLength = 4_000),
                    "points" to ArrayShape(StringShape(minLength = 1, maxLength = 1_000)),
                    "chapters" to
                        ArrayShape(
                            ObjectShape(
                                setOf("startMs", "title"),
                                mapOf("startMs" to place, "title" to StringShape(minLength = 1, maxLength = 200)),
                            ),
                        ),
                    "ads" to
                        ArrayShape(ObjectShape(setOf("startMs", "endMs"), mapOf("startMs" to place, "endMs" to place))),
                    "hasTranscript" to BooleanShape,
                ),
            )
    private val transcript =
        episodeKey +
            ObjectShape(
                setOf("changedAt", "audioMs", "paragraphs"),
                mapOf(
                    "changedAt" to timestamp,
                    "audioMs" to audioLength,
                    "paragraphs" to
                        ArrayShape(
                            ObjectShape(
                                setOf("startMs", "text"),
                                mapOf("startMs" to place, "text" to StringShape(minLength = 1)),
                            ),
                        ),
                ),
            )

    private fun file(
        records: String,
        record: ObjectShape,
        removed: ObjectShape?,
    ): ObjectShape {
        val collections = mutableMapOf<String, Shape>(records to ArrayShape(record))
        removed?.let { collections["removed"] = ArrayShape(it) }
        return header + ObjectShape(collections.keys, collections)
    }

    fun of(kind: Kind): ObjectShape =
        when (kind) {
            Kind.SUBSCRIPTIONS -> {
                file("podcasts", podcast, idRemoval)
            }

            Kind.SAVED -> {
                file("episodes", savedEpisode, episodeRemoval)
            }

            Kind.PROGRESS -> {
                file("episodes", episodeProgress, episodeRemoval)
            }

            Kind.PLAYLISTS -> {
                file("playlists", playlist, idRemoval)
            }

            Kind.BOOKMARKS -> {
                file("bookmarks", bookmark, idRemoval)
            }

            Kind.DIGESTS -> {
                file("digests", digest, episodeRemoval)
            }

            Kind.TRANSCRIPTS -> {
                file("episodes", transcript, episodeRemoval)
            }

            Kind.HISTORY -> {
                file("entries", historyEntry, null) +
                    ObjectShape(
                        setOf("year"),
                        mapOf("year" to NumberShape(integer = true, minimum = 2000.0, maximum = 9999.0)),
                    )
            }
        }
}
