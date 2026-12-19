package io.github.digster.sonic.core.sync

import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.JsonValue
import java.time.Duration
import java.time.Instant

enum class MergeMode { SYNC, FIRST_CONNECT }

/** A merge result the owner confirms before it is applied. */
enum class Guard(
    val wireName: String,
) {
    /** The merge would leave no followed shows on a device that had some. */
    CONFIRM_EMPTY_LIBRARY("confirm-empty-library"),
}

data class MergeResult(
    /** The merged file without `updatedAt` and `generatedBy`, in canonical shape. */
    val document: JsonObject,
    /** True when Drive's copy is missing or differs and must be replaced. */
    val uploadNeeded: Boolean,
    val guard: Guard? = null,
)

/**
 * Merging a device's data with Drive's file (schema/README.md, "Merging").
 * Mirrors `tools/src/sonic_tools/merge.py`; the fixtures in schema/fixtures/merge
 * hold both to the same results.
 *
 * Keyed files: per key, the latest of the local and remote record and marker
 * wins; on equal times a marker beats a record, then the greater canonical text
 * (by code point, which is UTF-8 byte order). Markers older than 90 days are
 * dropped. First connect removes nothing: a record that would lose to a marker
 * is kept and restamped with now. History is the union of both sides by id.
 * Unknown top-level fields come from the remote file, else from the local data.
 */
object Merge {
    val MARKER_LIFETIME: Duration = Duration.ofDays(90)

    /** Fields each writer sets for itself; a merge leaves them out. */
    private val HEADER = setOf("updatedAt", "generatedBy")

    private class Candidate(
        val item: JsonObject,
        val time: Instant,
        val isMarker: Boolean,
    ) {
        val text: String = CanonicalJson.write(item)
    }

    // Later time wins; on a tie a marker beats a record; then the greater canonical text.
    private val rank: Comparator<Candidate> =
        compareBy<Candidate> { it.time }
            .thenBy { it.isMarker }
            .thenComparing({ it.text }, CanonicalJson.codePointOrder)

    /**
     * Merges [local] (null when the device holds nothing of this kind) with [remote]
     * (null when the file is missing on Drive). Both must have passed validation.
     */
    fun merge(
        kind: Kind,
        local: JsonObject?,
        remote: JsonObject?,
        now: Instant,
        mode: MergeMode = MergeMode.SYNC,
    ): MergeResult {
        val localBody = body(kind, local)
        val remoteBody = body(kind, remote)
        val merged = LinkedHashMap<String, JsonValue>()
        merged["schemaVersion"] = JsonNumber.of(1)
        (if (remote != null) remoteBody else localBody)
            .members
            .filterKeys { it !in kind.knownTopLevel }
            .forEach { (name, value) -> merged[name] = value }
        if (kind.keyed) {
            val (records, markers) = mergeKeyed(kind, localBody, remoteBody, now, mode)
            merged[kind.records] = JsonArray(records)
            merged[kind.removed!!] = JsonArray(markers)
        } else {
            val years = listOf(localBody, remoteBody).mapNotNull { it["year"] as? JsonNumber }.map { it.double }.toSet()
            require(years.size == 1) { "history files disagree on the year or lack one: $years" }
            merged["year"] = (localBody["year"] ?: remoteBody["year"])!!
            merged[kind.records] = JsonArray(mergeHistory(localBody, remoteBody))
        }
        val document = Normalise.document(kind, JsonObject(merged))
        val upload = remote == null || CanonicalJson.write(document) != CanonicalJson.write(remoteBody)
        val guard =
            if (kind == Kind.SUBSCRIPTIONS && !localBody.array("podcasts").isNullOrEmpty() &&
                document.array("podcasts")!!.isEmpty()
            ) {
                Guard.CONFIRM_EMPTY_LIBRARY
            } else {
                null
            }
        return MergeResult(document, upload, guard)
    }

    /** A normalised copy without the per-writer header fields; empty for a missing side. */
    private fun body(
        kind: Kind,
        document: JsonObject?,
    ): JsonObject = document?.let { Normalise.document(kind, it).without(HEADER) } ?: JsonObject(emptyMap())

    private fun candidates(
        kind: Kind,
        body: JsonObject,
    ): List<Pair<List<String>, Candidate>> {
        val records =
            body.array(kind.records).orEmpty().map {
                it as JsonObject
                kind.key(it)!! to Candidate(it, Timestamps.parse(it.string(kind.timeField)!!), isMarker = false)
            }
        val markers =
            body.array(kind.removed!!).orEmpty().map {
                it as JsonObject
                kind.key(it)!! to Candidate(it, Timestamps.parse(it.string("removedAt")!!), isMarker = true)
            }
        return records + markers
    }

    private fun mergeKeyed(
        kind: Kind,
        local: JsonObject,
        remote: JsonObject,
        now: Instant,
        mode: MergeMode,
    ): Pair<List<JsonObject>, List<JsonObject>> {
        val byKey = LinkedHashMap<List<String>, MutableList<Candidate>>()
        (candidates(kind, local) + candidates(kind, remote)).forEach { (key, candidate) ->
            byKey.getOrPut(key) { mutableListOf() } += candidate
        }
        val cutoff = now.minus(MARKER_LIFETIME)
        val records = mutableListOf<JsonObject>()
        val markers = mutableListOf<JsonObject>()
        for (candidates in byKey.values) {
            val winner = candidates.maxWith(rank)
            if (winner.isMarker && mode == MergeMode.FIRST_CONNECT) {
                val live = candidates.filterNot { it.isMarker }
                if (live.isNotEmpty()) {
                    // Nothing is removed on first connect: keep the newest record and
                    // restamp it, so the other device keeps it as well.
                    records += live.maxWith(rank).item.with(kind.timeField, JsonString(Timestamps.format(now)))
                    continue
                }
            }
            when {
                !winner.isMarker -> records += winner.item
                winner.time >= cutoff -> markers += winner.item // an expired marker is dropped
            }
        }
        return records to markers
    }

    private fun mergeHistory(
        local: JsonObject,
        remote: JsonObject,
    ): List<JsonObject> {
        val byId = LinkedHashMap<String, JsonObject>()
        (local.array("entries").orEmpty() + remote.array("entries").orEmpty()).forEach {
            it as JsonObject
            val id = it.string("id")!!
            val current = byId[id]
            // Entries never change; on a clash keep the same survivor on every device.
            if (current == null ||
                CanonicalJson.codePointOrder.compare(CanonicalJson.write(it), CanonicalJson.write(current)) > 0
            ) {
                byId[id] = it
            }
        }
        return byId.values.toList()
    }
}
