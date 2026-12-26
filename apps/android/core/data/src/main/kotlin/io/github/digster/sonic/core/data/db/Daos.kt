package io.github.digster.sonic.core.data.db

import androidx.room.Dao
import androidx.room.Embedded
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.Query
import androidx.room.Upsert
import kotlinx.coroutines.flow.Flow

@Dao
interface PodcastDao {
    @Query("SELECT * FROM podcasts ORDER BY title COLLATE NOCASE")
    fun observeAll(): Flow<List<PodcastEntity>>

    @Query("SELECT * FROM podcasts WHERE id = :id")
    fun observe(id: String): Flow<PodcastEntity?>

    @Query("SELECT * FROM podcasts WHERE id = :id")
    suspend fun get(id: String): PodcastEntity?

    @Query("SELECT * FROM podcasts")
    suspend fun all(): List<PodcastEntity>

    @Upsert
    suspend fun upsert(podcast: PodcastEntity)

    @Query("DELETE FROM podcasts WHERE id = :id")
    suspend fun delete(id: String)
}

/** An episode with its show's title and artwork, for lists that mix shows. */
data class EpisodeRow(
    val podcastId: String,
    val guid: String,
    val title: String?,
    val publishedAt: Long?,
    val durationSec: Long?,
    val imageUrl: String?,
    val podcastTitle: String?,
    val podcastImageUrl: String?,
    val positionSec: Long?,
    val played: Boolean?,
)

/** An episode with what search looks at and filters by. */
data class SearchableRow(
    @Embedded val episode: EpisodeRow,
    /** When it was published, or first seen. */
    val listedAt: Long,
    val saved: Boolean,
    val downloaded: Boolean,
)

@Dao
interface EpisodeDao {
    @Query("SELECT * FROM episodes WHERE podcastId = :podcastId ORDER BY publishedAt DESC")
    fun observeForPodcast(podcastId: String): Flow<List<EpisodeEntity>>

    @Query("SELECT * FROM episodes WHERE podcastId = :podcastId AND guid = :guid")
    suspend fun get(
        podcastId: String,
        guid: String,
    ): EpisodeEntity?

    @Query("SELECT * FROM episodes WHERE podcastId = :podcastId AND guid = :guid")
    fun observe(
        podcastId: String,
        guid: String,
    ): Flow<EpisodeEntity?>

    @Query("SELECT guid, firstSeenAt FROM episodes WHERE podcastId = :podcastId")
    suspend fun firstSeen(podcastId: String): List<FirstSeen>

    /**
     * Episodes of followed shows that are still in their feeds and were
     * published at or after [since], newest first, with listening state: Home's
     * "New from your shows", which groups them by show.
     *
     * An undated episode is judged by when Sonic first saw it, so it shows up
     * once and then ages out like the rest. There is no row limit: a cap would
     * cut a show's group short at random, or hide a weekly show behind a daily one.
     */
    @Query(
        """
        SELECT e.podcastId, e.guid, e.title, e.publishedAt, e.durationSec, e.imageUrl,
               p.title AS podcastTitle, p.imageUrl AS podcastImageUrl,
               g.positionSec AS positionSec, g.played AS played
        FROM episodes e
        JOIN podcasts p ON p.id = e.podcastId
        LEFT JOIN progress g ON g.podcastId = e.podcastId AND g.episodeGuid = e.guid
        WHERE e.inFeed = 1 AND COALESCE(e.publishedAt, e.firstSeenAt) >= :since
        ORDER BY COALESCE(e.publishedAt, e.firstSeenAt) DESC, e.guid
        """,
    )
    fun observePublishedSince(since: Long): Flow<List<EpisodeRow>>

    /** When the latest episode in each show's feed came out, or was first seen if it has no date. */
    @Query(
        """
        SELECT podcastId AS id, MAX(COALESCE(publishedAt, firstSeenAt)) AS at
        FROM episodes WHERE inFeed = 1 GROUP BY podcastId
        """,
    )
    fun observeShowsUpdatedAt(): Flow<List<UpdatedAt>>

    /** Started but not finished, most recently touched first, for "Continue listening". */
    @Query(
        """
        SELECT e.podcastId, e.guid, e.title, e.publishedAt, e.durationSec, e.imageUrl,
               p.title AS podcastTitle, p.imageUrl AS podcastImageUrl,
               g.positionSec AS positionSec, g.played AS played
        FROM progress g
        JOIN episodes e ON e.podcastId = g.podcastId AND e.guid = g.episodeGuid
        LEFT JOIN podcasts p ON p.id = g.podcastId
        WHERE g.played = 0 AND g.positionSec > 0
        ORDER BY g.changedAt DESC
        LIMIT :limit
        """,
    )
    fun observeInProgress(limit: Int): Flow<List<EpisodeRow>>

    /** Every episode of every followed show, for searching (in no order; without its notes, which are long). */
    @Query(
        """
        SELECT e.podcastId, e.guid, e.title, e.publishedAt, e.durationSec, e.imageUrl,
               p.title AS podcastTitle, p.imageUrl AS podcastImageUrl,
               g.positionSec AS positionSec, g.played AS played,
               COALESCE(e.publishedAt, e.firstSeenAt) AS listedAt,
               s.podcastId IS NOT NULL AS saved, d.podcastId IS NOT NULL AS downloaded
        FROM episodes e
        JOIN podcasts p ON p.id = e.podcastId
        LEFT JOIN progress g ON g.podcastId = e.podcastId AND g.episodeGuid = e.guid
        LEFT JOIN saved s ON s.podcastId = e.podcastId AND s.episodeGuid = e.guid
        LEFT JOIN downloads d ON d.podcastId = e.podcastId AND d.episodeGuid = e.guid AND d.state = 'DONE'
        """,
    )
    fun observeSearchable(): Flow<List<SearchableRow>>

    @Upsert
    suspend fun upsert(episodes: List<EpisodeEntity>)

    @Query("UPDATE episodes SET inFeed = 0 WHERE podcastId = :podcastId")
    suspend fun markAllOutOfFeed(podcastId: String)

    @Query("DELETE FROM episodes WHERE podcastId = :podcastId")
    suspend fun deleteForPodcast(podcastId: String)
}

data class FirstSeen(
    val guid: String,
    val firstSeenAt: Long,
)

@Dao
interface ProgressDao {
    @Query("SELECT * FROM progress WHERE podcastId = :podcastId")
    fun observeForPodcast(podcastId: String): Flow<List<ProgressEntity>>

    @Query("SELECT * FROM progress WHERE podcastId = :podcastId AND episodeGuid = :guid")
    suspend fun get(
        podcastId: String,
        guid: String,
    ): ProgressEntity?

    @Query("SELECT * FROM progress WHERE podcastId = :podcastId AND episodeGuid = :guid")
    fun observe(
        podcastId: String,
        guid: String,
    ): Flow<ProgressEntity?>

    @Upsert
    suspend fun upsert(progress: ProgressEntity)

    @Query("SELECT * FROM progress")
    suspend fun all(): List<ProgressEntity>

    @Query("DELETE FROM progress WHERE podcastId = :podcastId AND episodeGuid = :guid")
    suspend fun delete(
        podcastId: String,
        guid: String,
    )
}

@Dao
interface SavedDao {
    @Query("SELECT * FROM saved ORDER BY savedAt DESC")
    fun observeAll(): Flow<List<SavedEntity>>

    /** The keys of a show's saved episodes. */
    @Query("SELECT episodeGuid FROM saved WHERE podcastId = :podcastId")
    fun observeKeys(podcastId: String): Flow<List<String>>

    @Query("SELECT * FROM saved WHERE podcastId = :podcastId AND episodeGuid = :guid")
    suspend fun get(
        podcastId: String,
        guid: String,
    ): SavedEntity?

    @Query("SELECT * FROM saved WHERE podcastId = :podcastId AND episodeGuid = :guid")
    fun observe(
        podcastId: String,
        guid: String,
    ): Flow<SavedEntity?>

    /** Saved episodes, newest saved first; the library's copy wins, the saved entry's cache fills in. */
    @Query(
        """
        SELECT s.podcastId, s.episodeGuid AS guid,
               COALESCE(e.title, s.title) AS title,
               COALESCE(e.publishedAt, s.publishedAt) AS publishedAt,
               COALESCE(e.durationSec, s.durationSec) AS durationSec,
               e.imageUrl AS imageUrl,
               COALESCE(p.title, s.podcastTitle) AS podcastTitle,
               p.imageUrl AS podcastImageUrl,
               g.positionSec AS positionSec, g.played AS played
        FROM saved s
        LEFT JOIN episodes e ON e.podcastId = s.podcastId AND e.guid = s.episodeGuid
        LEFT JOIN podcasts p ON p.id = s.podcastId
        LEFT JOIN progress g ON g.podcastId = s.podcastId AND g.episodeGuid = s.episodeGuid
        ORDER BY s.savedAt DESC
        """,
    )
    fun observeRows(): Flow<List<EpisodeRow>>

    @Upsert
    suspend fun upsert(saved: SavedEntity)

    @Query("SELECT * FROM saved")
    suspend fun all(): List<SavedEntity>

    @Query("DELETE FROM saved WHERE podcastId = :podcastId AND episodeGuid = :guid")
    suspend fun delete(
        podcastId: String,
        guid: String,
    )
}

@Dao
interface PlaylistDao {
    @Query("SELECT * FROM playlists ORDER BY name COLLATE NOCASE")
    fun observeAll(): Flow<List<PlaylistEntity>>

    @Query("SELECT * FROM playlist_items WHERE playlistId = :playlistId ORDER BY position")
    suspend fun items(playlistId: String): List<PlaylistItemEntity>

    @Upsert
    suspend fun upsert(playlist: PlaylistEntity)

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun insertItems(items: List<PlaylistItemEntity>)

    @Query("DELETE FROM playlist_items WHERE playlistId = :playlistId")
    suspend fun deleteItems(playlistId: String)

    @Query("DELETE FROM playlists WHERE id = :id")
    suspend fun delete(id: String)

    @Query("SELECT * FROM playlists WHERE id = :id")
    suspend fun get(id: String): PlaylistEntity?

    @Query("SELECT * FROM playlists")
    suspend fun allPlaylists(): List<PlaylistEntity>

    @Query("SELECT * FROM playlist_items ORDER BY playlistId, position")
    suspend fun allItems(): List<PlaylistItemEntity>

    @Query("SELECT * FROM playlists WHERE id = :id")
    fun observe(id: String): Flow<PlaylistEntity?>

    @Query(
        """
        SELECT p.id, p.name, p.source,
               (SELECT COUNT(*) FROM playlist_items i WHERE i.playlistId = p.id) AS itemCount,
               p.createdAt, p.changedAt
        FROM playlists p ORDER BY p.name COLLATE NOCASE
        """,
    )
    fun observeSummaries(): Flow<List<PlaylistSummary>>

    /**
     * A playlist's episodes with what a list shows of them. The library's own copy
     * wins; an episode from a show not followed falls back to the item's cached
     * details, and can play when the cache has its audio address.
     */
    @Query(
        """
        SELECT i.position, i.podcastId, i.episodeGuid AS guid,
               COALESCE(e.title, i.title) AS title,
               COALESCE(p.title, i.podcastTitle) AS podcastTitle,
               COALESCE(e.imageUrl, p.imageUrl) AS imageUrl,
               COALESCE(e.durationSec, i.durationSec) AS durationSec,
               g.positionSec AS positionSec, g.played AS played,
               COALESCE(e.enclosureUrl, i.enclosureUrl) IS NOT NULL AS playable
        FROM playlist_items i
        LEFT JOIN episodes e ON e.podcastId = i.podcastId AND e.guid = i.episodeGuid
        LEFT JOIN podcasts p ON p.id = i.podcastId
        LEFT JOIN progress g ON g.podcastId = i.podcastId AND g.episodeGuid = i.episodeGuid
        WHERE i.playlistId = :playlistId
        ORDER BY i.position
        """,
    )
    fun observeItemRows(playlistId: String): Flow<List<PlaylistItemRow>>

    /** The playlists that hold an episode. */
    @Query("SELECT playlistId FROM playlist_items WHERE podcastId = :podcastId AND episodeGuid = :guid")
    fun observeHolding(
        podcastId: String,
        guid: String,
    ): Flow<List<String>>

    /**
     * A playlist's cached copy of an episode: one that has its audio address, if
     * any does. Always the same one of several, so every reader agrees.
     */
    @Query(
        """
        SELECT * FROM playlist_items
        WHERE podcastId = :podcastId AND episodeGuid = :guid
        ORDER BY enclosureUrl IS NULL, playlistId
        LIMIT 1
        """,
    )
    suspend fun cachedItem(
        podcastId: String,
        guid: String,
    ): PlaylistItemEntity?
}

/** A playlist as the library lists it. */
data class PlaylistSummary(
    val id: String,
    val name: String,
    val source: String?,
    val itemCount: Int,
    /** Null for one whose file did not say. */
    val createdAt: Long? = null,
    val changedAt: Long = 0,
)

/** When something was last heard, by its id: the beginning of the latest stretch. */
data class HeardAt(
    val id: String,
    val at: Long,
)

/** When a show was last updated, by its id. */
data class UpdatedAt(
    val id: String,
    val at: Long,
)

/** A playlist entry with what a list shows of it. */
data class PlaylistItemRow(
    val position: Int,
    val podcastId: String,
    val guid: String,
    val title: String?,
    val podcastTitle: String?,
    val imageUrl: String?,
    val durationSec: Long?,
    val positionSec: Long?,
    val played: Boolean?,
    /** False when neither the library nor the cache knows the episode's audio. */
    val playable: Boolean,
)

/** A show that was listened to, whether or not it is still followed. */
data class HeardShow(
    val podcastId: String,
    /** Null when nothing knows its name any more. */
    val title: String?,
    val imageUrl: String?,
    val followed: Boolean,
)

@Dao
interface HistoryDao {
    @Insert(onConflict = OnConflictStrategy.IGNORE) // add-only: an entry never changes
    suspend fun insert(entry: HistoryEntity)

    @Query("SELECT * FROM history WHERE startedAt >= :from AND startedAt < :until ORDER BY startedAt")
    suspend fun between(
        from: Long,
        until: Long,
    ): List<HistoryEntity>

    /** The latest [limit] stretches, for the days they make (`ListeningDays`). */
    @Query("SELECT * FROM history ORDER BY startedAt DESC, id LIMIT :limit")
    fun observeLatest(limit: Int): Flow<List<HistoryEntity>>

    /** All of it, for the stats. */
    @Query("SELECT * FROM history")
    fun observeAll(): Flow<List<HistoryEntity>>

    /** When each show was last heard. Playback's saved places do not touch the history, so this is quiet. */
    @Query("SELECT podcastId AS id, MAX(startedAt) AS at FROM history GROUP BY podcastId")
    fun observeShowsHeardAt(): Flow<List<HeardAt>>

    /** When an episode of each playlist was last heard. */
    @Query(
        """
        SELECT i.playlistId AS id, MAX(h.startedAt) AS at
        FROM playlist_items i JOIN history h ON h.podcastId = i.podcastId AND h.episodeGuid = i.episodeGuid
        GROUP BY i.playlistId
        """,
    )
    fun observePlaylistsHeardAt(): Flow<List<HeardAt>>

    /** Every show in the history. One not followed is named from what is kept of its episodes. */
    @Query(
        """
        SELECT h.podcastId,
               COALESCE(p.title,
                   (SELECT i.podcastTitle FROM playlist_items i
                    WHERE i.podcastId = h.podcastId AND i.podcastTitle IS NOT NULL LIMIT 1),
                   (SELECT s.podcastTitle FROM saved s
                    WHERE s.podcastId = h.podcastId AND s.podcastTitle IS NOT NULL LIMIT 1),
                   (SELECT b.podcastTitle FROM bookmarks b
                    WHERE b.podcastId = h.podcastId AND b.podcastTitle IS NOT NULL LIMIT 1)) AS title,
               p.imageUrl AS imageUrl, p.id IS NOT NULL AS followed
        FROM (SELECT DISTINCT podcastId FROM history) h
        LEFT JOIN podcasts p ON p.id = h.podcastId
        """,
    )
    fun observeShows(): Flow<List<HeardShow>>

    /**
     * What lists show of the episodes heard in the latest [limit] stretches. The
     * library's copy wins; an episode of a show not followed falls back to what a
     * playlist or its saved entry keeps, and one that nothing knows has no title.
     */
    @Query(
        """
        SELECT h.podcastId, h.episodeGuid AS guid,
               COALESCE(e.title, i.title, s.title) AS title,
               COALESCE(e.publishedAt, i.publishedAt, s.publishedAt) AS publishedAt,
               COALESCE(e.durationSec, i.durationSec, s.durationSec) AS durationSec,
               e.imageUrl AS imageUrl,
               COALESCE(p.title, i.podcastTitle, s.podcastTitle) AS podcastTitle,
               p.imageUrl AS podcastImageUrl,
               g.positionSec AS positionSec, g.played AS played
        FROM (SELECT DISTINCT podcastId, episodeGuid
              FROM (SELECT podcastId, episodeGuid FROM history ORDER BY startedAt DESC, id LIMIT :limit)) h
        LEFT JOIN episodes e ON e.podcastId = h.podcastId AND e.guid = h.episodeGuid
        LEFT JOIN podcasts p ON p.id = h.podcastId
        LEFT JOIN saved s ON s.podcastId = h.podcastId AND s.episodeGuid = h.episodeGuid
        LEFT JOIN progress g ON g.podcastId = h.podcastId AND g.episodeGuid = h.episodeGuid
        LEFT JOIN playlist_items i ON i.rowid = (
            SELECT rowid FROM playlist_items
            WHERE podcastId = h.podcastId AND episodeGuid = h.episodeGuid
            ORDER BY enclosureUrl IS NULL, playlistId LIMIT 1)
        """,
    )
    fun observeLatestEpisodes(limit: Int): Flow<List<EpisodeRow>>

    /** The UTC years that have entries: one history file each. */
    @Query("SELECT DISTINCT CAST(strftime('%Y', startedAt / 1000, 'unixepoch') AS INTEGER) FROM history")
    suspend fun years(): List<Int>
}

@Dao
interface RemovalDao {
    @Upsert
    suspend fun upsert(marker: RemovalEntity)

    @Query("DELETE FROM removals WHERE kind = :kind AND key1 = :key1 AND key2 = :key2")
    suspend fun delete(
        kind: String,
        key1: String,
        key2: String = "",
    )

    @Query("SELECT * FROM removals WHERE kind = :kind")
    suspend fun forKind(kind: String): List<RemovalEntity>

    @Query("SELECT * FROM removals WHERE kind = :kind AND key1 = :key1 AND key2 = :key2")
    suspend fun get(
        kind: String,
        key1: String,
        key2: String = "",
    ): RemovalEntity?
}

/** An Up Next entry with what a list shows of it. */
data class QueueRow(
    val position: Int,
    val podcastId: String,
    val guid: String,
    val title: String?,
    val podcastTitle: String?,
    val imageUrl: String?,
    val durationSec: Long?,
    val positionSec: Long?,
    val played: Boolean?,
)

@Dao
interface QueueDao {
    @Query("SELECT * FROM queue ORDER BY position")
    fun observe(): Flow<List<QueueEntity>>

    @Query("SELECT * FROM queue ORDER BY position")
    suspend fun all(): List<QueueEntity>

    /** Episodes from shows not followed (from an imported playlist) fall back to the playlist's cached details. */
    @Query(
        """
        SELECT q.position, q.podcastId, q.episodeGuid AS guid,
               COALESCE(e.title, (SELECT i.title FROM playlist_items i
                   WHERE i.podcastId = q.podcastId AND i.episodeGuid = q.episodeGuid LIMIT 1)) AS title,
               COALESCE(p.title, (SELECT i.podcastTitle FROM playlist_items i
                   WHERE i.podcastId = q.podcastId AND i.episodeGuid = q.episodeGuid LIMIT 1)) AS podcastTitle,
               COALESCE(e.imageUrl, p.imageUrl) AS imageUrl,
               COALESCE(e.durationSec, (SELECT i.durationSec FROM playlist_items i
                   WHERE i.podcastId = q.podcastId AND i.episodeGuid = q.episodeGuid LIMIT 1)) AS durationSec,
               g.positionSec AS positionSec, g.played AS played
        FROM queue q
        LEFT JOIN episodes e ON e.podcastId = q.podcastId AND e.guid = q.episodeGuid
        LEFT JOIN podcasts p ON p.id = q.podcastId
        LEFT JOIN progress g ON g.podcastId = q.podcastId AND g.episodeGuid = q.episodeGuid
        ORDER BY q.position
        """,
    )
    fun observeRows(): Flow<List<QueueRow>>

    @Query("DELETE FROM queue")
    suspend fun clear()

    @Insert
    suspend fun insert(entries: List<QueueEntity>)
}

/** A download with what a list shows of it. */
data class DownloadRow(
    val podcastId: String,
    val guid: String,
    val state: DownloadState,
    val bytesDone: Long,
    val bytesTotal: Long?,
    val error: String?,
    val title: String?,
    val podcastTitle: String?,
    val imageUrl: String?,
    val durationSec: Long?,
    val positionSec: Long?,
    val played: Boolean?,
)

@Dao
interface DownloadDao {
    @Query("SELECT * FROM downloads WHERE podcastId = :podcastId AND episodeGuid = :guid")
    suspend fun get(
        podcastId: String,
        guid: String,
    ): DownloadEntity?

    @Query("SELECT * FROM downloads WHERE podcastId = :podcastId AND episodeGuid = :guid")
    fun observe(
        podcastId: String,
        guid: String,
    ): Flow<DownloadEntity?>

    @Upsert
    suspend fun upsert(download: DownloadEntity)

    @Query("DELETE FROM downloads WHERE podcastId = :podcastId AND episodeGuid = :guid")
    suspend fun delete(
        podcastId: String,
        guid: String,
    )

    @Query("SELECT * FROM downloads WHERE state IN ('QUEUED', 'DOWNLOADING')")
    suspend fun unfinished(): List<DownloadEntity>

    /** The keys of a show's episodes that are on the device. */
    @Query("SELECT episodeGuid FROM downloads WHERE podcastId = :podcastId AND state = 'DONE'")
    fun observeDoneKeys(podcastId: String): Flow<List<String>>

    @Query("SELECT * FROM downloads WHERE state = 'DONE'")
    suspend fun done(): List<DownloadEntity>

    /**
     * Finished downloads of episodes played since they finished: what "remove after
     * playing" removes. One downloaded after it was played (to hear it again) stays.
     */
    @Query(
        """
        SELECT d.* FROM downloads d
        JOIN progress g ON g.podcastId = d.podcastId AND g.episodeGuid = d.episodeGuid
        WHERE d.state = 'DONE' AND g.played = 1 AND g.changedAt >= d.finishedAt
        """,
    )
    fun observePlayedDone(): Flow<List<DownloadEntity>>

    @Query("SELECT COALESCE(SUM(bytesDone), 0) FROM downloads WHERE state = 'DONE'")
    fun observeBytesOnDisk(): Flow<Long>

    /** Newest request first; episodes from shows not followed fall back to a playlist's cached details. */
    @Query(
        """
        SELECT d.podcastId, d.episodeGuid AS guid, d.state, d.bytesDone, d.bytesTotal, d.error,
               COALESCE(e.title, (SELECT i.title FROM playlist_items i
                   WHERE i.podcastId = d.podcastId AND i.episodeGuid = d.episodeGuid LIMIT 1)) AS title,
               COALESCE(p.title, (SELECT i.podcastTitle FROM playlist_items i
                   WHERE i.podcastId = d.podcastId AND i.episodeGuid = d.episodeGuid LIMIT 1)) AS podcastTitle,
               COALESCE(e.imageUrl, p.imageUrl) AS imageUrl,
               COALESCE(e.durationSec, (SELECT i.durationSec FROM playlist_items i
                   WHERE i.podcastId = d.podcastId AND i.episodeGuid = d.episodeGuid LIMIT 1)) AS durationSec,
               g.positionSec AS positionSec, g.played AS played
        FROM downloads d
        LEFT JOIN episodes e ON e.podcastId = d.podcastId AND e.guid = d.episodeGuid
        LEFT JOIN podcasts p ON p.id = d.podcastId
        LEFT JOIN progress g ON g.podcastId = d.podcastId AND g.episodeGuid = d.episodeGuid
        ORDER BY d.requestedAt DESC
        """,
    )
    fun observeRows(): Flow<List<DownloadRow>>
}

@Dao
interface ChapterDao {
    @Query("SELECT * FROM chapters WHERE podcastId = :podcastId AND episodeGuid = :guid")
    suspend fun get(
        podcastId: String,
        guid: String,
    ): ChapterSetEntity?

    @Query("SELECT * FROM chapters WHERE podcastId = :podcastId AND episodeGuid = :guid")
    fun observe(
        podcastId: String,
        guid: String,
    ): Flow<ChapterSetEntity?>

    @Upsert
    suspend fun upsert(set: ChapterSetEntity)
}

/** A bookmark with what a list shows of its episode. */
data class BookmarkRow(
    val id: String,
    val podcastId: String,
    val guid: String,
    val positionSec: Long,
    val note: String?,
    /** When it was made; for one that does not say, when it last changed. */
    val madeAt: Long,
    val title: String?,
    val podcastTitle: String?,
    val imageUrl: String?,
    val publishedAt: Long?,
    val durationSec: Long?,
)

@Dao
interface BookmarkDao {
    /** Every bookmark; the library's copy of an episode wins, the bookmark's own fills in. */
    @Query(
        """
        SELECT b.id, b.podcastId, b.episodeGuid AS guid, b.positionSec, b.note,
               COALESCE(b.createdAt, b.changedAt) AS madeAt,
               COALESCE(e.title, b.title) AS title,
               COALESCE(p.title, b.podcastTitle) AS podcastTitle,
               COALESCE(e.imageUrl, p.imageUrl) AS imageUrl,
               COALESCE(e.publishedAt, b.publishedAt) AS publishedAt,
               COALESCE(e.durationSec, b.durationSec) AS durationSec
        FROM bookmarks b
        LEFT JOIN episodes e ON e.podcastId = b.podcastId AND e.guid = b.episodeGuid
        LEFT JOIN podcasts p ON p.id = b.podcastId
        """,
    )
    fun observeRows(): Flow<List<BookmarkRow>>

    @Query("SELECT COUNT(*) FROM bookmarks")
    fun observeCount(): Flow<Int>

    /** An episode's bookmarks, from its start to its end. */
    @Query(
        """
        SELECT * FROM bookmarks WHERE podcastId = :podcastId AND episodeGuid = :guid
        ORDER BY positionSec, COALESCE(createdAt, changedAt), id
        """,
    )
    fun observeForEpisode(
        podcastId: String,
        guid: String,
    ): Flow<List<BookmarkEntity>>

    /** One of an episode's bookmarks: a copy that knows the audio address, if any does. */
    @Query(
        """
        SELECT * FROM bookmarks WHERE podcastId = :podcastId AND episodeGuid = :guid
        ORDER BY enclosureUrl IS NULL, id LIMIT 1
        """,
    )
    suspend fun cached(
        podcastId: String,
        guid: String,
    ): BookmarkEntity?

    @Query("SELECT * FROM bookmarks WHERE id = :id")
    suspend fun get(id: String): BookmarkEntity?

    @Query("SELECT * FROM bookmarks")
    suspend fun all(): List<BookmarkEntity>

    @Upsert
    suspend fun upsert(bookmark: BookmarkEntity)

    @Query("DELETE FROM bookmarks WHERE id = :id")
    suspend fun delete(id: String)
}

/** A transcript on the device, with what a list shows of its episode. */
data class TranscriptRow(
    val podcastId: String,
    val guid: String,
    val url: String,
    val paragraphsJson: String,
    val title: String?,
    val podcastTitle: String?,
    val imageUrl: String?,
    val listedAt: Long,
)

@Dao
interface TranscriptDao {
    /** Every transcript on the device, the newest episode's first. */
    @Query(
        """
        SELECT t.podcastId, t.episodeGuid AS guid, t.url, t.paragraphsJson, e.title, p.title AS podcastTitle,
               COALESCE(e.imageUrl, p.imageUrl) AS imageUrl, COALESCE(e.publishedAt, e.firstSeenAt) AS listedAt
        FROM transcripts t
        JOIN episodes e ON e.podcastId = t.podcastId AND e.guid = t.episodeGuid
        JOIN podcasts p ON p.id = t.podcastId
        ORDER BY listedAt DESC, t.podcastId, t.episodeGuid
        """,
    )
    fun observeRows(): Flow<List<TranscriptRow>>

    @Query("SELECT * FROM transcripts WHERE podcastId = :podcastId AND episodeGuid = :guid")
    suspend fun get(
        podcastId: String,
        guid: String,
    ): TranscriptEntity?

    @Upsert
    suspend fun upsert(transcript: TranscriptEntity)

    /** Deletes an episode's transcript if it was read from [url]. */
    @Query("DELETE FROM transcripts WHERE podcastId = :podcastId AND episodeGuid = :guid AND url = :url")
    suspend fun deleteMade(
        podcastId: String,
        guid: String,
        url: String,
    )

    @Query("DELETE FROM transcripts WHERE podcastId = :podcastId")
    suspend fun deleteForPodcast(podcastId: String)
}

@Dao
interface DigestDao {
    @Query("SELECT * FROM digests WHERE podcastId = :podcastId AND episodeGuid = :guid")
    fun observe(
        podcastId: String,
        guid: String,
    ): Flow<DigestEntity?>

    @Query("SELECT * FROM digests WHERE podcastId = :podcastId AND episodeGuid = :guid")
    suspend fun get(
        podcastId: String,
        guid: String,
    ): DigestEntity?

    @Query("SELECT * FROM digests")
    suspend fun all(): List<DigestEntity>

    @Upsert
    suspend fun upsert(digest: DigestEntity)

    @Query("DELETE FROM digests WHERE podcastId = :podcastId AND episodeGuid = :guid")
    suspend fun delete(
        podcastId: String,
        guid: String,
    )
}
