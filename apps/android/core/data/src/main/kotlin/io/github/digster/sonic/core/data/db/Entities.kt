package io.github.digster.sonic.core.data.db

import androidx.room.Entity
import androidx.room.Index
import androidx.room.PrimaryKey

/*
 * The local database. Times are epoch milliseconds (UTC), the precision every
 * synced time has (schema/README.md). Tables that sync through Drive keep, per
 * record, the time it last changed and any fields this version does not know
 * (`extrasJson`, canonical JSON of the unknown members), so an older app never
 * strips what a newer one wrote. Removals leave a row in `removals`.
 */

/** A followed show: synced as a record of subscriptions.json, plus local refresh state. */
@Entity(tableName = "podcasts")
data class PodcastEntity(
    @PrimaryKey val id: String,
    val feedUrl: String,
    val title: String?,
    val author: String?,
    val description: String?,
    val imageUrl: String?,
    val link: String?,
    val language: String?,
    val explicit: Boolean?,
    /** episodic or serial. */
    val type: String?,
    val folder: String? = null,
    val itunesId: Long? = null,
    val podcastIndexId: Long? = null,
    val spotifyId: String? = null,
    // Per-show defaults, synced (a device may override them locally later).
    val playbackSpeed: Double? = null,
    val skipIntroSec: Int? = null,
    val skipOutroSec: Int? = null,
    val autoDownload: String? = null,
    val notifyNewEpisodes: Boolean? = null,
    val subscribedAt: Long,
    /** When the synced part of this record last changed: newest wins on merge. */
    val changedAt: Long,
    val extrasJson: String? = null,
    // Local only: conditional requests and error state of the feed refresh.
    val etag: String? = null,
    val lastModified: String? = null,
    val lastRefreshAt: Long? = null,
    val refreshError: String? = null,
    /** Its people, support links and recommended shows, as the feed gives them (`Credits`). */
    val creditsJson: String? = null,
)

/** An episode as last read from its feed. A local cache: not synced. */
@Entity(
    tableName = "episodes",
    primaryKeys = ["podcastId", "guid"],
    indices = [Index("publishedAt"), Index("firstSeenAt")],
)
data class EpisodeEntity(
    val podcastId: String,
    /** The contract's episodeGuid: the feed item's key. */
    val guid: String,
    val title: String?,
    val publishedAt: Long?,
    val enclosureUrl: String?,
    val enclosureType: String?,
    val enclosureLength: Long?,
    val durationSec: Long?,
    val season: Long?,
    val episode: Long?,
    val episodeType: String?,
    val explicit: Boolean?,
    val link: String?,
    val imageUrl: String?,
    val description: String?,
    val chaptersUrl: String?,
    /** The transcript to read, of those the feed names (`TranscriptReader.choose`). */
    val transcriptUrl: String? = null,
    /** When this device first saw the episode; drives "new" and notifications. */
    val firstSeenAt: Long,
    /** False once the episode has dropped out of its feed (it stays for progress and saves). */
    val inFeed: Boolean = true,
    /** The episode's own people and support links, when it has any (`Credits`). */
    val creditsJson: String? = null,
)

/** Played state and resume position: a record of progress.json. */
@Entity(tableName = "progress", primaryKeys = ["podcastId", "episodeGuid"])
data class ProgressEntity(
    val podcastId: String,
    val episodeGuid: String,
    val positionSec: Long,
    val durationSec: Long?,
    val played: Boolean,
    val changedAt: Long,
    val extrasJson: String? = null,
)

/** A saved episode: a record of saved.json, with cached details for display. */
@Entity(tableName = "saved", primaryKeys = ["podcastId", "episodeGuid"])
data class SavedEntity(
    val podcastId: String,
    val episodeGuid: String,
    val savedAt: Long?,
    val changedAt: Long,
    val title: String? = null,
    val podcastTitle: String? = null,
    val feedUrl: String? = null,
    val enclosureUrl: String? = null,
    val publishedAt: Long? = null,
    val durationSec: Long? = null,
    val extrasJson: String? = null,
)

/**
 * A bookmark: a moment in an episode, with a note if one was written. A record
 * of bookmarks.json, with the episode's details as a saved episode has them.
 */
@Entity(tableName = "bookmarks", indices = [Index("podcastId", "episodeGuid")])
data class BookmarkEntity(
    @PrimaryKey val id: String,
    val podcastId: String,
    val episodeGuid: String,
    val positionSec: Long,
    /** Never empty: null when there is none. */
    val note: String? = null,
    val createdAt: Long?,
    val changedAt: Long,
    val title: String? = null,
    val podcastTitle: String? = null,
    val feedUrl: String? = null,
    val enclosureUrl: String? = null,
    val publishedAt: Long? = null,
    val durationSec: Long? = null,
    val extrasJson: String? = null,
)

/** A manual playlist: with its items, one record of playlists.json. */
@Entity(tableName = "playlists")
data class PlaylistEntity(
    @PrimaryKey val id: String,
    val name: String,
    val createdAt: Long?,
    val changedAt: Long,
    /** Where an imported playlist came from, e.g. spotify. */
    val source: String? = null,
    val extrasJson: String? = null,
)

@Entity(tableName = "playlist_items", primaryKeys = ["playlistId", "position"], indices = [Index("playlistId")])
data class PlaylistItemEntity(
    val playlistId: String,
    /** Play order, from 0. */
    val position: Int,
    val podcastId: String,
    val episodeGuid: String,
    val title: String? = null,
    val podcastTitle: String? = null,
    val feedUrl: String? = null,
    val enclosureUrl: String? = null,
    val publishedAt: Long? = null,
    val durationSec: Long? = null,
    val extrasJson: String? = null,
)

/** One stretch of listening: an entry of history-<year>.json. Never changed once written. */
@Entity(tableName = "history", indices = [Index("startedAt"), Index("podcastId", "episodeGuid")])
data class HistoryEntity(
    @PrimaryKey val id: String,
    val podcastId: String,
    val episodeGuid: String,
    val startedAt: Long,
    val listenedSec: Long,
    val completed: Boolean? = null,
    val device: String? = null,
    val extrasJson: String? = null,
)

/**
 * A removal marker for any keyed Drive file (schema/README.md, "Merging").
 * [kind] is the file (subscriptions, saved, progress, playlists, bookmarks); [key1] and
 * [key2] are the record's key fields ([key2] is empty for id-keyed files).
 */
@Entity(tableName = "removals", primaryKeys = ["kind", "key1", "key2"])
data class RemovalEntity(
    val kind: String,
    val key1: String,
    val key2: String = "",
    val removedAt: Long,
    val extrasJson: String? = null,
)

/** Up Next: local to the device (decision D8). */
@Entity(tableName = "queue", primaryKeys = ["position"])
data class QueueEntity(
    val position: Int,
    val podcastId: String,
    val episodeGuid: String,
)

/** Where a download stands. */
enum class DownloadState {
    /** Waiting to start: for its turn, or for the network it is allowed to use. */
    QUEUED,
    DOWNLOADING,
    DONE,

    /** Gave up after retrying; [DownloadEntity.error] says why. Downloading again starts over. */
    FAILED,
}

/**
 * An episode's audio on this device, or on its way. Local only: each device
 * chooses what to keep offline. The file lives in the app's own storage under
 * [fileName], so the record survives the folder moving (to an SD card, say).
 */
@Entity(tableName = "downloads", primaryKeys = ["podcastId", "episodeGuid"], indices = [Index("requestedAt")])
data class DownloadEntity(
    val podcastId: String,
    val episodeGuid: String,
    /** The audio address it was fetched from. */
    val url: String,
    val fileName: String,
    val state: DownloadState,
    val bytesDone: Long = 0,
    /** Null until the server says how big the file is. */
    val bytesTotal: Long? = null,
    val requestedAt: Long,
    val finishedAt: Long? = null,
    /** True when automatic downloads fetched it rather than a tap. */
    val automatic: Boolean = false,
    val error: String? = null,
)

/**
 * An episode's chapters, as last found: a cache, not synced. [source] says
 * where they came from ([ChapterSource]); [chaptersJson] is Sonic's own
 * compact encoding of the list (see ChapterCodec). One row per episode, so an
 * episode without chapters is remembered as such and not fetched every time.
 */
@Entity(tableName = "chapters", primaryKeys = ["podcastId", "episodeGuid"])
data class ChapterSetEntity(
    val podcastId: String,
    val episodeGuid: String,
    val source: ChapterSource,
    val chaptersJson: String,
    val fetchedAt: Long,
)

/**
 * An episode's transcript as it was read: a cache, not synced, kept so it is
 * there offline. [paragraphsJson] is Sonic's own compact encoding (`TranscriptCodec`).
 */
@Entity(tableName = "transcripts", primaryKeys = ["podcastId", "episodeGuid"])
data class TranscriptEntity(
    val podcastId: String,
    val episodeGuid: String,
    /** The file it was read from: when the feed names another, it is read again. */
    val url: String,
    val paragraphsJson: String,
)

/**
 * What Sonic on the Mac made of an episode by listening to it (digests.json). It is made
 * and replaced as a whole, so [recordJson] is the record as Drive has it, with whatever a
 * later version put in it (`DigestRepository` reads it).
 */
@Entity(tableName = "digests", primaryKeys = ["podcastId", "episodeGuid"])
data class DigestEntity(
    val podcastId: String,
    val episodeGuid: String,
    val changedAt: Long,
    /** Whether Drive has a transcript of it, for an episode whose publisher gives none. */
    val hasTranscript: Boolean,
    val recordJson: String,
)

/** Where an episode's chapters came from. */
enum class ChapterSource {
    /** The podcast:chapters JSON file the feed names: preferred, it is the richer of the two. */
    JSON,

    /** ID3 CHAP frames inside the audio file, read by the player. */
    EMBEDDED,

    /** Looked for and none found. */
    NONE,
}
