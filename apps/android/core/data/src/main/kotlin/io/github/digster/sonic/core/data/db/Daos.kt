package io.github.digster.sonic.core.data.db

import androidx.room.Dao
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

@Dao
interface EpisodeDao {
    @Query("SELECT * FROM episodes WHERE podcastId = :podcastId ORDER BY publishedAt DESC")
    fun observeForPodcast(podcastId: String): Flow<List<EpisodeEntity>>

    @Query("SELECT * FROM episodes WHERE podcastId = :podcastId AND guid = :guid")
    suspend fun get(
        podcastId: String,
        guid: String,
    ): EpisodeEntity?

    @Query("SELECT guid, firstSeenAt FROM episodes WHERE podcastId = :podcastId")
    suspend fun firstSeen(podcastId: String): List<FirstSeen>

    /** The newest episodes of followed shows, with listening state, for Home. */
    @Query(
        """
        SELECT e.podcastId, e.guid, e.title, e.publishedAt, e.durationSec, e.imageUrl,
               p.title AS podcastTitle, p.imageUrl AS podcastImageUrl,
               g.positionSec AS positionSec, g.played AS played
        FROM episodes e
        JOIN podcasts p ON p.id = e.podcastId
        LEFT JOIN progress g ON g.podcastId = e.podcastId AND g.episodeGuid = e.guid
        WHERE e.inFeed = 1
        ORDER BY e.publishedAt DESC
        LIMIT :limit
        """,
    )
    fun observeLatest(limit: Int): Flow<List<EpisodeRow>>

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

    @Upsert
    suspend fun upsert(progress: ProgressEntity)
}

@Dao
interface SavedDao {
    @Query("SELECT * FROM saved ORDER BY savedAt DESC")
    fun observeAll(): Flow<List<SavedEntity>>

    @Upsert
    suspend fun upsert(saved: SavedEntity)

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
}

@Dao
interface HistoryDao {
    @Insert(onConflict = OnConflictStrategy.IGNORE) // add-only: an entry never changes
    suspend fun insert(entry: HistoryEntity)

    @Query("SELECT * FROM history WHERE startedAt >= :from AND startedAt < :until ORDER BY startedAt")
    suspend fun between(
        from: Long,
        until: Long,
    ): List<HistoryEntity>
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
               e.durationSec AS durationSec,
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
