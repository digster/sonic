package io.github.digster.sonic.core.data.sync

import androidx.room.withTransaction
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.sync.Kind
import io.github.digster.sonic.core.sync.Normalise
import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonValue
import kotlinx.coroutines.flow.Flow
import timber.log.Timber
import java.security.MessageDigest
import java.time.LocalDate
import java.time.ZoneOffset

/**
 * This device's side of sync: the database read as Drive documents, and a
 * merged document written back.
 *
 * A [Snapshot] remembers each record as it was read. Applying a merge changes
 * only the keys whose merged state differs, and skips any key that changed on
 * this device since the snapshot (a position saved by the player mid-sync, an
 * unfollow): the merge did not see that change, so writing over it would lose
 * it. The skipped key is merged at the next sync instead.
 */
class LocalSyncData(
    private val db: SonicDatabase,
) {
    private val log get() = Timber.tag("sonic.sync")

    /** One key on this device: its record and its removal marker, each as canonical text. */
    internal data class KeyState(
        val record: String?,
        val marker: String?,
    )

    /** One Drive document's worth of this device's data, as read at one moment. */
    class Snapshot internal constructor(
        val kind: Kind,
        /** The year of a history file; null for the others. */
        val year: Int?,
        /** The document without its header (`updatedAt`, `generatedBy`), ready to merge. */
        val document: JsonObject,
        internal val states: Map<List<String>, KeyState>,
        /** History only: the entries held, by id. */
        internal val historyIds: Set<String>,
    ) {
        /** The records held (history: entries), not counting removal markers. */
        val recordKeys: Set<List<String>>
            get() =
                if (kind ==
                    Kind.HISTORY
                ) {
                    historyIds.map { listOf(it) }.toSet()
                } else {
                    states.filterValues { it.record != null }.keys
                }
    }

    /** What applying a merged document did. */
    data class Applied(
        /** Keys (history: entries) written. */
        val changed: Int,
        /** Keys left alone because they changed here during the sync. */
        val skipped: Int,
        /** Shows to read from their feeds: new here, or moved to a new address. */
        val toRefresh: List<String>,
        /** [digest] of what this device holds right after, read in the same transaction. */
        val digest: String?,
    )

    /**
     * Fires after each write to a table Drive carries, with the tables written.
     * Sync after a change listens to this (and, through [fingerprint], ignores
     * writes that change nothing Drive carries).
     */
    fun changes(): Flow<Set<String>> = db.invalidationTracker.createFlow(*SYNCED_TABLES, emitInitialState = false)

    /** The UTC years this device has history for; one file each. */
    suspend fun historyYears(): Set<Int> =
        db
            .history()
            .years()
            .filter { it in MIN_YEAR..MAX_YEAR }
            .toSet()

    /**
     * Reads one document. [topLevel] holds the file's unknown top-level fields
     * from the last sync, which this device keeps for the file but has no
     * table for (schema/README.md, "Unknown fields").
     */
    suspend fun snapshot(
        kind: Kind,
        year: Int? = null,
        topLevel: JsonObject? = null,
    ): Snapshot =
        db.withTransaction {
            val members = LinkedHashMap<String, JsonValue>()
            topLevel?.members?.forEach { (name, value) -> if (name !in kind.knownTopLevel) members[name] = value }
            members["schemaVersion"] = JsonNumber.of(1)
            if (kind == Kind.HISTORY) {
                requireNotNull(year) { "a history snapshot needs its year" }
                val from =
                    LocalDate
                        .of(year, 1, 1)
                        .atStartOfDay(ZoneOffset.UTC)
                        .toInstant()
                        .toEpochMilli()
                val until =
                    LocalDate
                        .of(year + 1, 1, 1)
                        .atStartOfDay(ZoneOffset.UTC)
                        .toInstant()
                        .toEpochMilli()
                val entries =
                    db
                        .history()
                        .between(from, until)
                        .filter {
                            SyncRecords.validId(it.id) &&
                                SyncRecords.validEpisodeKey(it.podcastId, it.episodeGuid)
                        }
                members["year"] = JsonNumber.of(year)
                members["entries"] = JsonArray(entries.map(SyncRecords::history))
                return@withTransaction Snapshot(
                    kind,
                    year,
                    JsonObject(members),
                    emptyMap(),
                    entries.map { it.id }.toSet(),
                )
            }
            val records = records(kind)
            val markers =
                db
                    .removals()
                    .forKind(kind.wireName)
                    .filter {
                        if (kind.keyFields.size ==
                            1
                        ) {
                            SyncRecords.validId(it.key1)
                        } else {
                            SyncRecords.validEpisodeKey(it.key1, it.key2)
                        }
                    }.map { SyncRecords.marker(kind, it) }
            val states = LinkedHashMap<List<String>, KeyState>()
            records.forEach { states[kind.key(it)!!] = KeyState(SyncRecords.text(it), null) }
            markers.forEach { marker ->
                val key = kind.key(marker)!!
                states[key] = (states[key] ?: KeyState(null, null)).copy(marker = SyncRecords.text(marker))
            }
            members[kind.records] = JsonArray(records)
            members[kind.removed!!] = JsonArray(markers)
            Snapshot(kind, null, JsonObject(members), states, emptySet())
        }

    /** Writes [merged] (the merge of [snapshot] with Drive's copy) into the database, in one transaction. */
    suspend fun apply(
        snapshot: Snapshot,
        merged: JsonObject,
    ): Applied {
        val kind = snapshot.kind
        if (kind == Kind.HISTORY) {
            // Add-only: insert the entries this device lacks; nothing is ever changed or removed.
            val added =
                merged
                    .array("entries")
                    .orEmpty()
                    .map { it as JsonObject }
                    .filter { it.string("id") !in snapshot.historyIds }
            val digest =
                db.withTransaction {
                    added.forEach { db.history().insert(SyncRecords.toHistory(it)) }
                    digest(snapshot(kind, snapshot.year))
                }
            return Applied(added.size, 0, emptyList(), digest)
        }
        val records = merged.array(kind.records).orEmpty().associateBy { kind.key(it as JsonObject)!! }
        val markers = merged.array(kind.removed!!).orEmpty().associateBy { kind.key(it as JsonObject)!! }
        var changed = 0
        var skipped = 0
        val toRefresh = mutableListOf<String>()
        var digest: String? = null
        db.withTransaction {
            for (key in snapshot.states.keys + records.keys + markers.keys) {
                val record = records[key] as JsonObject?
                val marker = markers[key] as JsonObject?
                val target = KeyState(record?.let(SyncRecords::text), marker?.let(SyncRecords::text))
                val before = snapshot.states[key] ?: KeyState(null, null)
                if (target == before) continue
                if (current(kind, key) != before) {
                    skipped++
                    continue
                }
                val wroteRecord = writeRecord(kind, key, record, toRefresh)
                val wroteMarker = writeMarker(kind, key, marker, before.marker != null)
                if (wroteRecord || wroteMarker) changed++
            }
            digest = digest(snapshot(kind))
        }
        if (skipped > 0) log.i("%s: %d changed here during the sync; merged next time", kind.wireName, skipped)
        return Applied(changed, skipped, toRefresh, digest)
    }

    /**
     * A digest of everything this device would sync. Sync started by a local
     * change compares it with [SyncReport.fingerprint] of the last sync, so
     * writes that change nothing Drive carries (a feed refresh's bookkeeping,
     * sync's own writes) cost no request.
     */
    suspend fun fingerprint(): String {
        val digests = mutableMapOf<String, String?>()
        for (kind in Kind.MERGED) digests[fileName(kind, null)] = digest(snapshot(kind))
        for (year in historyYears()) digests[fileName(Kind.HISTORY, year)] = digest(snapshot(Kind.HISTORY, year))
        return combine(digests)
    }

    /**
     * A digest of the records and markers in [snapshot]; null when it holds
     * none. The file's unknown top-level fields are left out: no table here
     * holds them. In canonical order, since a query without one gives any.
     */
    internal fun digest(snapshot: Snapshot): String? {
        val kind = snapshot.kind
        val held =
            listOfNotNull(kind.records, kind.removed)
                .associateWith { JsonArray(snapshot.document.array(it).orEmpty()) }
        if (held.values.all { it.items.isEmpty() }) return null
        return sha256(SyncRecords.text(Normalise.document(kind, JsonObject(held))))
    }

    private suspend fun records(kind: Kind): List<JsonObject> =
        when (kind) {
            Kind.SUBSCRIPTIONS -> {
                db
                    .podcasts()
                    .all()
                    .filter { SyncRecords.validId(it.id) }
                    .map(SyncRecords::podcast)
            }

            Kind.SAVED -> {
                db
                    .saved()
                    .all()
                    .filter {
                        SyncRecords.validEpisodeKey(
                            it.podcastId,
                            it.episodeGuid,
                        )
                    }.map(SyncRecords::saved)
            }

            Kind.PROGRESS -> {
                db
                    .progress()
                    .all()
                    .filter { SyncRecords.validEpisodeKey(it.podcastId, it.episodeGuid) }
                    .map(SyncRecords::progress)
            }

            Kind.PLAYLISTS -> {
                val items = db.playlists().allItems().groupBy { it.playlistId }
                db
                    .playlists()
                    .allPlaylists()
                    .filter { SyncRecords.validId(it.id) }
                    .map { SyncRecords.playlist(it, items[it.id].orEmpty()) }
            }

            Kind.BOOKMARKS -> {
                db
                    .bookmarks()
                    .all()
                    .filter { SyncRecords.validId(it.id) && SyncRecords.validEpisodeKey(it.podcastId, it.episodeGuid) }
                    .map(SyncRecords::bookmark)
            }

            Kind.DIGESTS -> {
                db
                    .digests()
                    .all()
                    .filter { SyncRecords.validEpisodeKey(it.podcastId, it.episodeGuid) }
                    .mapNotNull(DigestFiles::record)
            }

            Kind.TRANSCRIPTS -> {
                error("a transcript's file is no part of a merge")
            }

            Kind.HISTORY -> {
                error("history is read by year")
            }
        }

    /** A key's state in the database now, read the way [snapshot] reads it. */
    private suspend fun current(
        kind: Kind,
        key: List<String>,
    ): KeyState {
        val record =
            when (kind) {
                Kind.SUBSCRIPTIONS -> {
                    db.podcasts().get(key[0])?.let(SyncRecords::podcast)
                }

                Kind.SAVED -> {
                    db.saved().get(key[0], key[1])?.let(SyncRecords::saved)
                }

                Kind.PROGRESS -> {
                    db.progress().get(key[0], key[1])?.let(SyncRecords::progress)
                }

                Kind.PLAYLISTS -> {
                    db
                        .playlists()
                        .get(
                            key[0],
                        )?.let { SyncRecords.playlist(it, db.playlists().items(it.id)) }
                }

                Kind.BOOKMARKS -> {
                    db.bookmarks().get(key[0])?.let(SyncRecords::bookmark)
                }

                Kind.DIGESTS -> {
                    db.digests().get(key[0], key[1])?.let(DigestFiles::record)
                }

                Kind.TRANSCRIPTS -> {
                    error("a transcript's file is no part of a merge")
                }

                Kind.HISTORY -> {
                    error("history has no keyed state")
                }
            }
        val marker =
            db
                .removals()
                .get(
                    kind.wireName,
                    key[0],
                    key.getOrElse(1) { "" },
                )?.let { SyncRecords.marker(kind, it) }
        return KeyState(record?.let(SyncRecords::text), marker?.let(SyncRecords::text))
    }

    /** Puts the merged record in place, or removes the local one; true if the database changed. */
    private suspend fun writeRecord(
        kind: Kind,
        key: List<String>,
        record: JsonObject?,
        toRefresh: MutableList<String>,
    ): Boolean {
        when (kind) {
            Kind.SUBSCRIPTIONS -> {
                val existing = db.podcasts().get(key[0])
                if (record == null) {
                    if (existing == null) return false
                    // As unfollowing here does: progress and saves stay, they are the owner's.
                    db.podcasts().delete(key[0])
                    db.episodes().deleteForPodcast(key[0])
                    db.transcripts().deleteForPodcast(key[0])
                    log.i("unfollowed %s (from Drive)", key[0])
                    return true
                }
                val podcast = SyncRecords.toPodcast(record, existing)
                if (podcast == existing) return false
                db.podcasts().upsert(podcast)
                if (existing == null || existing.feedUrl != podcast.feedUrl) toRefresh += podcast.id
                return true
            }

            Kind.SAVED -> {
                if (record == null) {
                    db.saved().delete(key[0], key[1])
                } else {
                    db.saved().upsert(SyncRecords.toSaved(record))
                }
            }

            Kind.PROGRESS -> {
                if (record == null) {
                    db.progress().delete(key[0], key[1])
                } else {
                    db.progress().upsert(SyncRecords.toProgress(record))
                }
            }

            Kind.PLAYLISTS -> {
                db.playlists().deleteItems(key[0])
                if (record == null) {
                    db.playlists().delete(key[0])
                } else {
                    val (playlist, items) = SyncRecords.toPlaylist(record)
                    db.playlists().upsert(playlist)
                    db.playlists().insertItems(items)
                }
            }

            Kind.BOOKMARKS -> {
                if (record == null) {
                    db.bookmarks().delete(key[0])
                } else {
                    db.bookmarks().upsert(SyncRecords.toBookmark(record))
                }
            }

            Kind.DIGESTS -> {
                // Its transcript was of the digest there was; it is fetched again when it is opened.
                db.transcripts().deleteMade(key[0], key[1], DigestFiles.MADE)
                if (record == null) {
                    db.digests().delete(key[0], key[1])
                } else {
                    db.digests().upsert(DigestFiles.entity(record))
                }
            }

            Kind.TRANSCRIPTS -> {
                error("a transcript's file is no part of a merge")
            }

            Kind.HISTORY -> {
                error("history is add-only")
            }
        }
        return true
    }

    private suspend fun writeMarker(
        kind: Kind,
        key: List<String>,
        marker: JsonObject?,
        hadMarker: Boolean,
    ): Boolean {
        if (marker != null) {
            db.removals().upsert(SyncRecords.toMarker(kind, marker))
            return true
        }
        if (!hadMarker) return false
        db.removals().delete(kind.wireName, key[0], key.getOrElse(1) { "" })
        return true
    }

    companion object {
        /** The years a history file may have (schema/history.schema.json). */
        const val MIN_YEAR = 2000
        const val MAX_YEAR = 9999

        /** One fingerprint of the [digest] of each file, by name; an empty file is the same as none. */
        internal fun combine(digests: Map<String, String?>): String =
            sha256(
                digests.entries
                    .filter { it.value != null }
                    .sortedBy { it.key }
                    .joinToString("\n") { "${it.key} ${it.value}" },
            )

        private fun sha256(text: String): String =
            MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).joinToString("") { "%02x".format(it) }

        private val SYNCED_TABLES =
            arrayOf(
                "podcasts",
                "saved",
                "progress",
                "playlists",
                "playlist_items",
                "bookmarks",
                "digests",
                "history",
                "removals",
            )
    }
}
