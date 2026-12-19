package io.github.digster.sonic.core.sync

import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.JsonValue

/**
 * Brings a Drive file into canonical shape before writing or comparing: known
 * timestamps in canonical form, records and markers in canonical order. Unknown
 * fields are left as they are; the canonical writer fixes key order and number
 * form everywhere. Mirrors `normalise` in `tools/src/sonic_tools/canonical.py`,
 * including its tolerance of malformed input, which the validator reports.
 */
object Normalise {
    fun document(
        kind: Kind,
        document: JsonObject,
    ): JsonObject {
        val members = LinkedHashMap(document.members)
        members.timestamp("updatedAt")
        (members[kind.records] as? JsonArray)?.let { records ->
            val fixed =
                records.items.map { record ->
                    if (record !is JsonObject) return@map record
                    var out = record.timestamps(kind.recordTimestamps)
                    val items = out["items"]
                    if (kind == Kind.PLAYLISTS && items is JsonArray) {
                        // Playlist items keep their play order.
                        out =
                            out.with(
                                "items",
                                JsonArray(
                                    items.items.map {
                                        (it as? JsonObject)?.timestamps(setOf("publishedAt"))
                                            ?: it
                                    },
                                ),
                            )
                    }
                    out
                }
            members[kind.records] = JsonArray(sorted(fixed, kind::sortKey))
        }
        kind.removed?.let { name ->
            (members[name] as? JsonArray)?.let { markers ->
                val fixed = markers.items.map { (it as? JsonObject)?.timestamps(setOf("removedAt")) ?: it }
                members[name] = JsonArray(sorted(fixed, kind::key))
            }
        }
        return JsonObject(members)
    }

    /** The canonical text of a whole Drive file. */
    fun write(
        kind: Kind,
        document: JsonObject,
    ): String = CanonicalJson.write(document(kind, document))

    /** Sorts by [key] (code point order, field by field); leaves malformed arrays as they are. */
    private fun sorted(
        items: List<JsonValue>,
        key: (JsonObject) -> List<String>?,
    ): List<JsonValue> {
        val keys = items.map { (it as? JsonObject)?.let(key) ?: return items }
        return items.indices.sortedWith { i, j -> compareKeys(keys[i], keys[j]) }.map(items::get)
    }

    /** Field by field, each by code point. */
    private fun compareKeys(
        a: List<String>,
        b: List<String>,
    ): Int {
        for ((x, y) in a.zip(b)) {
            val order = CanonicalJson.codePointOrder.compare(x, y)
            if (order != 0) return order
        }
        return 0
    }

    private fun MutableMap<String, JsonValue>.timestamp(name: String) {
        val value = (this[name] as? JsonString)?.value ?: return
        runCatching { Timestamps.canonical(value) }.onSuccess { this[name] = JsonString(it) }
    }

    private fun JsonObject.timestamps(names: Set<String>): JsonObject {
        val members = LinkedHashMap(members)
        names.forEach { members.timestamp(it) }
        return JsonObject(members)
    }
}
