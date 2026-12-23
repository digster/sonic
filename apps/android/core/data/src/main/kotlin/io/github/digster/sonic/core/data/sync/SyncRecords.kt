package io.github.digster.sonic.core.data.sync

import io.github.digster.sonic.core.data.db.BookmarkEntity
import io.github.digster.sonic.core.data.db.HistoryEntity
import io.github.digster.sonic.core.data.db.PlaylistEntity
import io.github.digster.sonic.core.data.db.PlaylistItemEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.ProgressEntity
import io.github.digster.sonic.core.data.db.RemovalEntity
import io.github.digster.sonic.core.data.db.SavedEntity
import io.github.digster.sonic.core.sync.Kind
import io.github.digster.sonic.core.sync.Timestamps
import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonBool
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.JsonSyntaxException
import io.github.digster.sonic.core.sync.json.JsonValue
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import java.time.Instant

/**
 * Database rows as Drive records and back (schema/README.md, "The files").
 *
 * Each synced row keeps the members this version does not know in
 * `extrasJson`: the record with every known field taken out, nested objects
 * (a show's `ids` and `settings`) included, so an unknown member inside them
 * survives as well. Writing a record lays the known fields over those extras.
 * The contract says writers keep what they do not understand; this is how.
 */
internal object SyncRecords {
    private val PODCAST_FIELDS =
        setOf("id", "feedUrl", "changedAt", "subscribedAt", "title", "author", "artworkUrl", "folder")
    private val PODCAST_NESTED =
        mapOf(
            "ids" to setOf("itunes", "podcastIndex", "spotify"),
            "settings" to setOf("playbackSpeed", "skipIntroSec", "skipOutroSec", "autoDownload", "notifyNewEpisodes"),
        )
    private val EPISODE_KEY = setOf("podcastId", "episodeGuid")
    private val EPISODE_CACHE = setOf("title", "podcastTitle", "feedUrl", "enclosureUrl", "publishedAt", "durationSec")
    private val SAVED_FIELDS = EPISODE_KEY + EPISODE_CACHE + setOf("changedAt", "savedAt")
    private val BOOKMARK_FIELDS =
        EPISODE_KEY + EPISODE_CACHE + setOf("id", "positionSec", "note", "changedAt", "createdAt")
    private val PROGRESS_FIELDS = EPISODE_KEY + setOf("changedAt", "positionSec", "durationSec", "played")
    private val HISTORY_FIELDS = EPISODE_KEY + setOf("id", "startedAt", "listenedSec", "completed", "device")
    private val PLAYLIST_FIELDS = setOf("id", "name", "changedAt", "createdAt", "source", "items")
    private val ITEM_FIELDS = EPISODE_KEY + EPISODE_CACHE

    /** The largest whole number every platform reads exactly: 2^53. */
    private const val MAX_SAFE = 9_007_199_254_740_992L

    private val UUID = Regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")

    // Settings newer than the table that keeps the rest.

    /**
     * The chapters a show skips. They came after the tables had been made, and stay among
     * the fields that a version without them keeps for later ones: nothing has to be moved
     * when that version is updated, and records write them back as they do the others.
     */
    fun skipChapters(extrasJson: String?): List<String> {
        val settings = extras(extrasJson)?.get("settings") as? JsonObject
        return (settings?.get("skipChapters") as? JsonArray)?.items.orEmpty().mapNotNull { (it as? JsonString)?.value }
    }

    /** [extrasJson] with these [rules] in place of the ones it has; null when nothing is left in it. */
    fun withSkipChapters(
        extrasJson: String?,
        rules: List<String>,
    ): String? {
        val out = LinkedHashMap(extras(extrasJson)?.members.orEmpty())
        val settings = LinkedHashMap((out["settings"] as? JsonObject)?.members.orEmpty())
        if (rules.isEmpty()) {
            settings.remove("skipChapters")
        } else {
            settings["skipChapters"] = JsonArray(rules.map(::JsonString))
        }
        if (settings.isEmpty()) out.remove("settings") else out["settings"] = JsonObject(settings)
        return if (out.isEmpty()) null else CanonicalJson.write(JsonObject(out)).trim()
    }

    // Writing rows as records.

    fun podcast(row: PodcastEntity): JsonObject {
        val known = Members()
        known["id"] = JsonString(row.id)
        known["feedUrl"] = JsonString(row.feedUrl)
        known["changedAt"] = time(row.changedAt)
        known["subscribedAt"] = time(row.subscribedAt)
        known["title"] = row.title?.let(::JsonString)
        known["author"] = row.author?.let(::JsonString)
        known["artworkUrl"] = row.imageUrl?.let(::JsonString)
        known["folder"] = row.folder?.let(::JsonString)
        known["ids"] =
            Members()
                .apply {
                    this["itunes"] = row.itunesId?.let { JsonNumber.of(it) }
                    this["podcastIndex"] = row.podcastIndexId?.let { JsonNumber.of(it) }
                    this["spotify"] = row.spotifyId?.let(::JsonString)
                }.objectOrNull()
        known["settings"] =
            Members()
                .apply {
                    this["playbackSpeed"] = row.playbackSpeed?.let { JsonNumber.of(it) }
                    this["skipIntroSec"] = row.skipIntroSec?.let { JsonNumber.of(it) }
                    this["skipOutroSec"] = row.skipOutroSec?.let { JsonNumber.of(it) }
                    this["autoDownload"] = row.autoDownload?.let(::JsonString)
                    this["notifyNewEpisodes"] = row.notifyNewEpisodes?.let(::JsonBool)
                }.objectOrNull()
        return overlay(extras(row.extrasJson), known.toObject())
    }

    fun saved(row: SavedEntity): JsonObject {
        val known = episodeKey(row.podcastId, row.episodeGuid)
        known["changedAt"] = time(row.changedAt)
        known["savedAt"] = row.savedAt?.let(::time)
        episodeCache(
            known,
            row.title,
            row.podcastTitle,
            row.feedUrl,
            row.enclosureUrl,
            row.publishedAt,
            row.durationSec,
        )
        return overlay(extras(row.extrasJson), known.toObject())
    }

    fun bookmark(row: BookmarkEntity): JsonObject {
        val known = episodeKey(row.podcastId, row.episodeGuid)
        known["id"] = JsonString(row.id)
        known["positionSec"] = JsonNumber.of(row.positionSec.coerceIn(0, MAX_SAFE))
        known["note"] = row.note?.let(::JsonString)
        known["changedAt"] = time(row.changedAt)
        known["createdAt"] = row.createdAt?.let(::time)
        episodeCache(
            known,
            row.title,
            row.podcastTitle,
            row.feedUrl,
            row.enclosureUrl,
            row.publishedAt,
            row.durationSec,
        )
        return overlay(extras(row.extrasJson), known.toObject())
    }

    fun progress(row: ProgressEntity): JsonObject {
        val known = episodeKey(row.podcastId, row.episodeGuid)
        known["changedAt"] = time(row.changedAt)
        known["positionSec"] = JsonNumber.of(row.positionSec.coerceIn(0, MAX_SAFE))
        known["durationSec"] = row.durationSec?.let { JsonNumber.of(it.coerceIn(0, MAX_SAFE)) }
        known["played"] = JsonBool(row.played)
        return overlay(extras(row.extrasJson), known.toObject())
    }

    fun history(row: HistoryEntity): JsonObject {
        val known = episodeKey(row.podcastId, row.episodeGuid)
        known["id"] = JsonString(row.id)
        known["startedAt"] = time(row.startedAt)
        known["listenedSec"] = JsonNumber.of(row.listenedSec.coerceIn(0, MAX_SAFE))
        known["completed"] = row.completed?.let(::JsonBool)
        known["device"] = row.device?.let(::JsonString)
        return overlay(extras(row.extrasJson), known.toObject())
    }

    fun playlist(
        row: PlaylistEntity,
        items: List<PlaylistItemEntity>,
    ): JsonObject {
        val known = Members()
        known["id"] = JsonString(row.id)
        known["name"] = JsonString(row.name)
        known["changedAt"] = time(row.changedAt)
        known["createdAt"] = row.createdAt?.let(::time)
        known["source"] = row.source?.let(::JsonString)
        known["items"] =
            JsonArray(
                items.sortedBy { it.position }.filter { validEpisodeKey(it.podcastId, it.episodeGuid) }.map { item ->
                    val fields = episodeKey(item.podcastId, item.episodeGuid)
                    episodeCache(
                        fields,
                        item.title,
                        item.podcastTitle,
                        item.feedUrl,
                        item.enclosureUrl,
                        item.publishedAt,
                        item.durationSec,
                    )
                    overlay(extras(item.extrasJson), fields.toObject())
                },
            )
        return overlay(extras(row.extrasJson), known.toObject())
    }

    fun marker(
        kind: Kind,
        row: RemovalEntity,
    ): JsonObject {
        val known =
            if (kind.keyFields.size ==
                1
            ) {
                Members().also { it["id"] = JsonString(row.key1) }
            } else {
                episodeKey(row.key1, row.key2)
            }
        known["removedAt"] = time(row.removedAt)
        return overlay(extras(row.extrasJson), known.toObject())
    }

    // Reading records as rows.

    /**
     * A show from its record. [existing] is this device's row, whose feed
     * details (title, artwork…) win over the record's copies: those are caches
     * each device fills from the feed itself. Refresh state is kept unless the
     * feed has moved, when the old address's validators no longer apply.
     */
    fun toPodcast(
        record: JsonObject,
        existing: PodcastEntity?,
    ): PodcastEntity {
        val ids = record["ids"] as? JsonObject
        val settings = record["settings"] as? JsonObject
        val feedUrl = record.string("feedUrl")!!
        val changedAt = millis(record, "changedAt")!!
        val moved = existing != null && existing.feedUrl != feedUrl
        return PodcastEntity(
            id = record.string("id")!!,
            feedUrl = feedUrl,
            title = existing?.title ?: record.string("title"),
            author = existing?.author ?: record.string("author"),
            description = existing?.description,
            imageUrl = existing?.imageUrl ?: record.string("artworkUrl"),
            link = existing?.link,
            language = existing?.language,
            explicit = existing?.explicit,
            type = existing?.type,
            folder = record.string("folder"),
            itunesId = ids?.let { long(it, "itunes") },
            podcastIndexId = ids?.let { long(it, "podcastIndex") },
            spotifyId = ids?.string("spotify"),
            playbackSpeed = (settings?.get("playbackSpeed") as? JsonNumber)?.double,
            skipIntroSec = settings?.let { long(it, "skipIntroSec")?.toInt() },
            skipOutroSec = settings?.let { long(it, "skipOutroSec")?.toInt() },
            autoDownload = settings?.string("autoDownload"),
            notifyNewEpisodes = (settings?.get("notifyNewEpisodes") as? JsonBool)?.value,
            subscribedAt = millis(record, "subscribedAt") ?: existing?.subscribedAt ?: changedAt,
            changedAt = changedAt,
            extrasJson = extrasOf(record, PODCAST_FIELDS, PODCAST_NESTED),
            etag = if (moved) null else existing?.etag,
            lastModified = if (moved) null else existing?.lastModified,
            lastRefreshAt = existing?.lastRefreshAt,
            refreshError = if (moved) null else existing?.refreshError,
        )
    }

    fun toSaved(record: JsonObject) =
        SavedEntity(
            podcastId = record.string("podcastId")!!,
            episodeGuid = record.string("episodeGuid")!!,
            savedAt = millis(record, "savedAt"),
            changedAt = millis(record, "changedAt")!!,
            title = record.string("title"),
            podcastTitle = record.string("podcastTitle"),
            feedUrl = record.string("feedUrl"),
            enclosureUrl = record.string("enclosureUrl"),
            publishedAt = millis(record, "publishedAt"),
            durationSec = long(record, "durationSec"),
            extrasJson = extrasOf(record, SAVED_FIELDS),
        )

    fun toBookmark(record: JsonObject) =
        BookmarkEntity(
            id = record.string("id")!!,
            podcastId = record.string("podcastId")!!,
            episodeGuid = record.string("episodeGuid")!!,
            positionSec = long(record, "positionSec") ?: 0,
            note = record.string("note"),
            createdAt = millis(record, "createdAt"),
            changedAt = millis(record, "changedAt")!!,
            title = record.string("title"),
            podcastTitle = record.string("podcastTitle"),
            feedUrl = record.string("feedUrl"),
            enclosureUrl = record.string("enclosureUrl"),
            publishedAt = millis(record, "publishedAt"),
            durationSec = long(record, "durationSec"),
            extrasJson = extrasOf(record, BOOKMARK_FIELDS),
        )

    fun toProgress(record: JsonObject) =
        ProgressEntity(
            podcastId = record.string("podcastId")!!,
            episodeGuid = record.string("episodeGuid")!!,
            positionSec = long(record, "positionSec") ?: 0,
            durationSec = long(record, "durationSec"),
            played = (record["played"] as? JsonBool)?.value ?: false,
            changedAt = millis(record, "changedAt")!!,
            extrasJson = extrasOf(record, PROGRESS_FIELDS),
        )

    fun toHistory(record: JsonObject) =
        HistoryEntity(
            id = record.string("id")!!,
            podcastId = record.string("podcastId")!!,
            episodeGuid = record.string("episodeGuid")!!,
            startedAt = millis(record, "startedAt")!!,
            listenedSec = long(record, "listenedSec") ?: 0,
            completed = (record["completed"] as? JsonBool)?.value,
            device = record.string("device"),
            extrasJson = extrasOf(record, HISTORY_FIELDS),
        )

    fun toPlaylist(record: JsonObject): Pair<PlaylistEntity, List<PlaylistItemEntity>> {
        val id = record.string("id")!!
        val playlist =
            PlaylistEntity(
                id = id,
                name = record.string("name")!!,
                createdAt = millis(record, "createdAt"),
                changedAt = millis(record, "changedAt")!!,
                source = record.string("source"),
                extrasJson = extrasOf(record, PLAYLIST_FIELDS),
            )
        val items =
            record.array("items").orEmpty().mapIndexed { position, value ->
                val item = value as JsonObject
                PlaylistItemEntity(
                    playlistId = id,
                    position = position,
                    podcastId = item.string("podcastId")!!,
                    episodeGuid = item.string("episodeGuid")!!,
                    title = item.string("title"),
                    podcastTitle = item.string("podcastTitle"),
                    feedUrl = item.string("feedUrl"),
                    enclosureUrl = item.string("enclosureUrl"),
                    publishedAt = millis(item, "publishedAt"),
                    durationSec = long(item, "durationSec"),
                    extrasJson = extrasOf(item, ITEM_FIELDS),
                )
            }
        return playlist to items
    }

    fun toMarker(
        kind: Kind,
        marker: JsonObject,
    ): RemovalEntity {
        val key = kind.key(marker)!!
        return RemovalEntity(
            kind = kind.wireName,
            key1 = key[0],
            key2 = key.getOrElse(1) { "" },
            removedAt = millis(marker, "removedAt")!!,
            extrasJson = extrasOf(marker, kind.keyFields.toSet() + "removedAt"),
        )
    }

    // Keys the contract accepts. A row with any other is kept on the device but
    // not written to Drive, where it would make the whole file invalid.

    fun validId(id: String): Boolean = UUID.matches(id)

    fun validEpisodeKey(
        podcastId: String,
        guid: String,
    ): Boolean = validId(podcastId) && guid.isNotEmpty() && guid.codePointCount(0, guid.length) <= 4096

    /** Canonical text: how two copies of a record are compared. */
    fun text(record: JsonObject): String = CanonicalJson.write(record)

    // Helpers.

    /** An insertion-ordered set of members that drops nulls, so optional fields are simply left out. */
    private class Members {
        private val map = LinkedHashMap<String, JsonValue>()

        operator fun set(
            name: String,
            value: JsonValue?,
        ) {
            if (value != null) map[name] = value
        }

        fun toObject() = JsonObject(map)

        fun objectOrNull() = if (map.isEmpty()) null else JsonObject(map)
    }

    private fun episodeKey(
        podcastId: String,
        guid: String,
    ) = Members().apply {
        this["podcastId"] = JsonString(podcastId)
        this["episodeGuid"] = JsonString(guid)
    }

    private fun episodeCache(
        into: Members,
        title: String?,
        podcastTitle: String?,
        feedUrl: String?,
        enclosureUrl: String?,
        publishedAt: Long?,
        durationSec: Long?,
    ) {
        into["title"] = title?.let(::JsonString)
        into["podcastTitle"] = podcastTitle?.let(::JsonString)
        into["feedUrl"] = feedUrl?.let(::JsonString)
        into["enclosureUrl"] = enclosureUrl?.let(::JsonString)
        into["publishedAt"] = publishedAt?.let(::time)
        into["durationSec"] = durationSec?.let { JsonNumber.of(it.coerceIn(0, MAX_SAFE)) }
    }

    private fun time(millis: Long): JsonString = JsonString(Timestamps.format(Instant.ofEpochMilli(millis)))

    private fun millis(
        record: JsonObject,
        name: String,
    ): Long? = record.string(name)?.let { Timestamps.parse(it).toEpochMilli() }

    /** A whole number of the record as a Long, clamped to what every platform reads exactly. */
    private fun long(
        record: JsonObject,
        name: String,
    ): Long? = (record[name] as? JsonNumber)?.double?.coerceIn(0.0, MAX_SAFE.toDouble())?.toLong()

    private fun extras(json: String?): JsonObject? =
        json?.let {
            try {
                StrictJsonParser.parse(it) as? JsonObject
            } catch (_: JsonSyntaxException) {
                null
            }
        }

    /** [known] laid over [extras]; nested objects are combined, so unknown members inside them stay. */
    private fun overlay(
        extras: JsonObject?,
        known: JsonObject,
    ): JsonObject {
        if (extras == null) return known
        val out = LinkedHashMap(extras.members)
        known.members.forEach { (name, value) ->
            val under = out[name]
            out[name] = if (under is JsonObject && value is JsonObject) overlay(under, value) else value
        }
        return JsonObject(out)
    }

    /** The members of [record] this version does not know, as canonical JSON; null when there are none. */
    private fun extrasOf(
        record: JsonObject,
        known: Set<String>,
        nested: Map<String, Set<String>> = emptyMap(),
    ): String? {
        val out = LinkedHashMap<String, JsonValue>()
        record.members.forEach { (name, value) ->
            val inner = nested[name]
            when {
                inner != null && value is JsonObject -> {
                    value.without(inner).takeIf { it.members.isNotEmpty() }?.let { out[name] = it }
                }

                name in known || inner != null -> {
                    // A field this version stores in a column.
                }

                else -> {
                    out[name] = value
                }
            }
        }
        return if (out.isEmpty()) null else CanonicalJson.write(JsonObject(out)).trimEnd()
    }
}
