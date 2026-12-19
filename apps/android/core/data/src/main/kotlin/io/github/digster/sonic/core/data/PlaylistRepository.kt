package io.github.digster.sonic.core.data

import androidx.room.withTransaction
import io.github.digster.sonic.core.data.db.PlaylistEntity
import io.github.digster.sonic.core.data.db.PlaylistItemEntity
import io.github.digster.sonic.core.data.db.PlaylistItemRow
import io.github.digster.sonic.core.data.db.PlaylistSummary
import io.github.digster.sonic.core.data.db.RemovalEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.sync.Kind
import io.github.digster.sonic.core.sync.Outcome
import io.github.digster.sonic.core.sync.Timestamps
import io.github.digster.sonic.core.sync.Validator
import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import kotlinx.coroutines.flow.Flow
import timber.log.Timber
import java.util.UUID

/** What importing a playlists file did. */
sealed interface PlaylistImportResult {
    data class Imported(
        /** New playlists, and ones the file had a newer copy of. */
        val added: Int,
        /** Playlists already here, as new as the file's copy or newer. */
        val unchanged: Int,
    ) : PlaylistImportResult

    /** Not a playlists file this app can read; [reason] is for the log. */
    data class Rejected(
        val reason: String,
    ) : PlaylistImportResult

    /** Written by a newer Sonic: refused rather than half read (schema/README.md, "Reading a file"). */
    data object Newer : PlaylistImportResult
}

/**
 * Manual playlists (playlists.json). Each playlist is one record for sync: every
 * change, to its name or its items, stamps `changedAt`, and deleting one leaves
 * a removal marker so the deletion reaches other devices.
 *
 * Items keep cached episode details (title, show, audio address) so a playlist
 * can show and play episodes from shows that are not followed, such as those in
 * a playlist brought over from Spotify.
 */
class PlaylistRepository(
    private val db: SonicDatabase,
    private val clock: Clock = Clock.SYSTEM,
) {
    private val log get() = Timber.tag("sonic.playlists")

    fun observeAll(): Flow<List<PlaylistSummary>> = db.playlists().observeSummaries()

    fun observe(id: String): Flow<PlaylistEntity?> = db.playlists().observe(id)

    fun observeItems(id: String): Flow<List<PlaylistItemRow>> = db.playlists().observeItemRows(id)

    /** Creates an empty playlist and returns its id. */
    suspend fun create(name: String): String {
        val id = UUID.randomUUID().toString()
        val now = clock.nowMillis()
        db.playlists().upsert(PlaylistEntity(id, checkName(name), createdAt = now, changedAt = now))
        log.i("created playlist %s", id)
        return id
    }

    suspend fun rename(
        id: String,
        name: String,
    ) = db.withTransaction {
        val playlist = db.playlists().get(id) ?: return@withTransaction
        val clean = checkName(name)
        if (clean == playlist.name) return@withTransaction
        db.playlists().upsert(playlist.copy(name = clean, changedAt = clock.nowMillis()))
    }

    /** Deletes a playlist, leaving a removal marker for sync. */
    suspend fun delete(id: String) =
        db.withTransaction {
            db.playlists().get(id) ?: return@withTransaction
            db.playlists().deleteItems(id)
            db.playlists().delete(id)
            db.removals().upsert(RemovalEntity(KIND_PLAYLISTS, id, removedAt = clock.nowMillis()))
            log.i("deleted playlist %s", id)
        }

    /**
     * Adds an episode at the end, with the details the library has of it. Returns
     * false when the playlist already has it (an episode appears at most once) or
     * is gone.
     */
    suspend fun add(
        id: String,
        ref: EpisodeRef,
    ): Boolean =
        db.withTransaction {
            val items = db.playlists().items(id)
            if (db.playlists().get(id) == null || items.any { it.ref == ref }) return@withTransaction false
            val episode = db.episodes().get(ref.podcastId, ref.guid)
            val podcast = db.podcasts().get(ref.podcastId)
            val item =
                PlaylistItemEntity(
                    playlistId = id,
                    position = items.size,
                    podcastId = ref.podcastId,
                    episodeGuid = ref.guid,
                    title = episode?.title,
                    podcastTitle = podcast?.title,
                    feedUrl = podcast?.feedUrl,
                    enclosureUrl = episode?.enclosureUrl,
                    publishedAt = episode?.publishedAt,
                    durationSec = episode?.durationSec,
                )
            writeItems(id, items + item)
            true
        }

    suspend fun remove(
        id: String,
        ref: EpisodeRef,
    ) = editItems(id) { items -> items.filterNot { it.ref == ref } }

    /** Puts the playlist's items in [order]; items [order] leaves out keep their relative order at the end. */
    suspend fun reorder(
        id: String,
        order: List<EpisodeRef>,
    ) = editItems(id) { items ->
        val byRef = items.associateBy { it.ref }
        val listed = order.distinct().mapNotNull { byRef[it] }
        listed + items.filterNot { it in listed }
    }

    /**
     * Imports a playlists file, such as the one `sonic-tools spotify-import` writes.
     * Playlists keep their ids, so importing the same file twice changes nothing.
     * A playlist already here is replaced only when the file's copy is newer; one
     * that is added comes back even if it was deleted here, because importing it
     * is a fresh choice. The file's `removed` list is ignored: an import adds.
     */
    suspend fun import(bytes: ByteArray): PlaylistImportResult {
        val result = Validator.validate(Kind.PLAYLISTS, bytes)
        when (result.outcome) {
            Outcome.NEWER -> return PlaylistImportResult.Newer
            Outcome.INVALID -> return PlaylistImportResult.Rejected(result.errors.firstOrNull().orEmpty())
            Outcome.VALID -> Unit
        }
        val playlists =
            result.document!!
                .array("playlists")
                .orEmpty()
                .map { it as JsonObject }
        var added = 0
        var unchanged = 0
        db.withTransaction {
            val now = clock.nowMillis()
            for (record in playlists) {
                val id = record.string("id")!!
                val changedAt = Timestamps.parse(record.string("changedAt")!!).toEpochMilli()
                val existing = db.playlists().get(id)
                if (existing != null && existing.changedAt >= changedAt) {
                    unchanged++
                    continue
                }
                // Stamped now: on this device the import is the newest change.
                db.playlists().upsert(
                    PlaylistEntity(
                        id = id,
                        name = record.string("name")!!,
                        createdAt = record.string("createdAt")?.let { Timestamps.parse(it).toEpochMilli() } ?: now,
                        changedAt = now,
                        source = record.string("source"),
                        extrasJson = extras(record, PLAYLIST_FIELDS),
                    ),
                )
                writeItems(
                    id,
                    record.array("items").orEmpty().mapIndexed {
                        i,
                        item,
                        ->
                        item(id, i, item as JsonObject)
                    },
                )
                db.removals().delete(KIND_PLAYLISTS, id, "")
                added++
            }
        }
        log.i("imported playlists: %d added, %d unchanged", added, unchanged)
        return PlaylistImportResult.Imported(added, unchanged)
    }

    private fun item(
        playlistId: String,
        position: Int,
        record: JsonObject,
    ) = PlaylistItemEntity(
        playlistId = playlistId,
        position = position,
        podcastId = record.string("podcastId")!!,
        episodeGuid = record.string("episodeGuid")!!,
        title = record.string("title"),
        podcastTitle = record.string("podcastTitle"),
        feedUrl = record.string("feedUrl"),
        enclosureUrl = record.string("enclosureUrl"),
        publishedAt = record.string("publishedAt")?.let { Timestamps.parse(it).toEpochMilli() },
        // The schema allows only whole, non-negative seconds here.
        durationSec = (record.members["durationSec"] as? JsonNumber)?.double?.toLong(),
        extrasJson = extras(record, ITEM_FIELDS),
    )

    /** Fields this version does not know, kept so a newer app's additions survive (schema/README.md). */
    private fun extras(
        record: JsonObject,
        known: Set<String>,
    ): String? = record.without(known).takeIf { it.members.isNotEmpty() }?.let { CanonicalJson.write(it).trimEnd() }

    private suspend fun editItems(
        id: String,
        change: (List<PlaylistItemEntity>) -> List<PlaylistItemEntity>,
    ) = db.withTransaction {
        val items = db.playlists().items(id)
        val changed = change(items)
        if (changed.map { it.ref } == items.map { it.ref }) return@withTransaction
        writeItems(id, changed)
    }

    /** Rewrites the items with dense positions and stamps the playlist as changed. */
    private suspend fun writeItems(
        id: String,
        items: List<PlaylistItemEntity>,
    ) {
        db.playlists().deleteItems(id)
        db.playlists().insertItems(items.mapIndexed { index, item -> item.copy(playlistId = id, position = index) })
        db.playlists().get(id)?.let { db.playlists().upsert(it.copy(changedAt = clock.nowMillis())) }
    }

    private val PlaylistItemEntity.ref get() = EpisodeRef(podcastId, episodeGuid)

    companion object {
        const val KIND_PLAYLISTS = "playlists"

        /** The contract's limit (schema/playlists.schema.json), counted in code points. */
        const val MAX_NAME_LENGTH = 200

        private val PLAYLIST_FIELDS = setOf("id", "name", "changedAt", "createdAt", "source", "items")
        private val ITEM_FIELDS =
            setOf(
                "podcastId",
                "episodeGuid",
                "title",
                "podcastTitle",
                "feedUrl",
                "enclosureUrl",
                "publishedAt",
                "durationSec",
            )

        /** A name the contract accepts: trimmed, not empty, at most 200 code points. */
        fun isValidName(name: String): Boolean {
            val trimmed = name.trim()
            return trimmed.isNotEmpty() && trimmed.codePointCount(0, trimmed.length) <= MAX_NAME_LENGTH
        }

        private fun checkName(name: String): String {
            require(isValidName(name)) { "a playlist name is 1 to $MAX_NAME_LENGTH characters" }
            return name.trim()
        }
    }
}
