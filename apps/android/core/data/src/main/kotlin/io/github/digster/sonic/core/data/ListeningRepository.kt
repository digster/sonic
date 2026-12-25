package io.github.digster.sonic.core.data

import android.net.Uri
import androidx.room.withTransaction
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.data.db.HeardShow
import io.github.digster.sonic.core.data.db.HistoryEntity
import io.github.digster.sonic.core.data.db.ProgressEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.download.DownloadRepository
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.ListeningDay
import io.github.digster.sonic.core.model.ListeningDays
import io.github.digster.sonic.core.model.ListeningStretch
import io.github.digster.sonic.core.model.SecureAddress
import io.github.digster.sonic.core.model.SharedEpisode
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import timber.log.Timber
import java.time.ZoneId
import java.util.UUID

/** Everything the player needs to start an episode, resolved from the library. */
data class PlayableEpisode(
    val podcastId: String,
    val guid: String,
    val title: String?,
    val podcastTitle: String?,
    val audioUrl: String,
    val artworkUrl: String?,
    val durationSec: Long?,
    /** Where it was left: the saved position, or 0 for a new or already played episode. */
    val resumeAtSec: Long,
    /** What its show has of its own; for playback, its speed and skips. */
    val show: ShowSettings,
    /** Where it streams from, also when it plays from a download: a speaker cannot read this phone's files. */
    val streamUrl: String? = null,
    /** The audio's type as the feed gives it. */
    val audioType: String? = null,
) {
    /** Where it goes on by itself: where it was left, or the end of the show's intro. */
    val startAtSec: Long get() = show.trim.start(resumeAtSec, durationSec)
}

/**
 * Listening state: where each episode stands (progress.json) and what was
 * listened to when (history-<year>.json). Every write carries the time it was
 * made, from [clock], so Drive sync can merge it later.
 */
class ListeningRepository(
    private val db: SonicDatabase,
    private val clock: Clock = Clock.SYSTEM,
    /** Where downloaded audio is found; without it every episode streams. */
    private val downloads: DownloadRepository? = null,
) {
    private val log get() = Timber.tag("sonic.player")

    /**
     * The episode with its audio, artwork and resume point; null if it is unknown or
     * has no audio. The library's own copy (from the feed) comes first. An episode
     * from a show that is not followed, such as one in an imported playlist, plays
     * from the details a playlist or saved entry cached for it. A finished
     * download plays from its file, so it works offline.
     */
    suspend fun playable(
        podcastId: String,
        guid: String,
    ): PlayableEpisode? {
        val podcast = db.podcasts().get(podcastId)
        val episode = db.episodes().get(podcastId, guid)
        val cached = if (episode?.enclosureUrl != null) null else db.cachedEpisode(podcastId, guid)
        val local = downloads?.localFile(EpisodeRef(podcastId, guid))?.let { Uri.fromFile(it).toString() }
        val stream = episode?.enclosureUrl ?: cached?.audioUrl
        val audio = local ?: stream ?: return null
        val progress = db.progress().get(podcastId, guid)
        val resume = if (progress == null || progress.played) 0 else progress.positionSec
        return PlayableEpisode(
            podcastId = podcastId,
            guid = guid,
            title = episode?.title ?: cached?.title,
            podcastTitle = podcast?.title ?: cached?.podcastTitle,
            audioUrl = audio,
            artworkUrl = (episode?.imageUrl ?: podcast?.imageUrl)?.let(SecureAddress::of),
            durationSec = progress?.durationSec ?: episode?.durationSec ?: cached?.durationSec,
            resumeAtSec = resume,
            show = podcast?.let(::ShowSettings) ?: ShowSettings(),
            streamUrl = stream,
            audioType = episode?.enclosureType,
        )
    }

    /** A show's own settings, as they change here or through sync; none for a show that is not followed. */
    fun observeShowSettings(podcastId: String): Flow<ShowSettings> =
        db
            .podcasts()
            .observe(podcastId)
            .map { it?.let(::ShowSettings) ?: ShowSettings() }
            .distinctUntilChanged()

    /**
     * The details a playlist or saved entry keeps of an episode, if one does:
     * all there is to show of an episode the library does not have.
     */
    suspend fun cachedDetails(ref: EpisodeRef): CachedEpisode? = db.cachedEpisode(ref.podcastId, ref.guid)

    /** What is handed to another app to share the episode, at [positionSec] when given; null when nothing is known of it. */
    suspend fun shared(
        ref: EpisodeRef,
        positionSec: Long? = null,
    ): SharedEpisode? {
        val episode = db.episodes().get(ref.podcastId, ref.guid)
        val podcast = db.podcasts().get(ref.podcastId)
        val cached = cachedDetails(ref)
        return SharedEpisode.of(
            title = episode?.title ?: cached?.title,
            show = podcast?.title ?: cached?.podcastTitle,
            page = episode?.link,
            showPage = podcast?.link,
            positionSec = positionSec,
        )
    }

    /** Where one episode stands, as it changes; null before it is first played or marked. */
    fun observeProgress(ref: EpisodeRef): Flow<ProgressEntity?> = db.progress().observe(ref.podcastId, ref.guid)

    /**
     * Records where an episode stands. Writing the same state again is skipped,
     * so a paused player does not keep producing changes for sync to carry.
     */
    suspend fun saveProgress(
        podcastId: String,
        guid: String,
        positionSec: Long,
        durationSec: Long?,
        played: Boolean,
    ) {
        db.withTransaction {
            val current = db.progress().get(podcastId, guid)
            val unchanged =
                current != null &&
                    current.positionSec == positionSec &&
                    current.played == played &&
                    (durationSec == null || current.durationSec == durationSec)
            if (unchanged) return@withTransaction
            db.progress().upsert(
                ProgressEntity(
                    podcastId = podcastId,
                    episodeGuid = guid,
                    positionSec = positionSec,
                    durationSec = durationSec ?: current?.durationSec,
                    played = played,
                    changedAt = clock.nowMillis(),
                    extrasJson = current?.extrasJson,
                ),
            )
            // A record and a marker never exist for the same key (schema/README.md, rules).
            db.removals().delete(KIND_PROGRESS, podcastId, guid)
        }
    }

    /** Marks an episode played (or not) from a list, without playing it. */
    suspend fun markPlayed(
        podcastId: String,
        guid: String,
        played: Boolean,
    ) = saveProgress(podcastId, guid, positionSec = 0, durationSec = null, played = played)

    /** Adds one stretch of listening to the history. Entries are never changed afterwards. */
    suspend fun recordListening(
        podcastId: String,
        guid: String,
        startedAtMillis: Long,
        listenedSec: Long,
        completed: Boolean,
    ) {
        db.history().insert(
            HistoryEntity(
                id = UUID.randomUUID().toString(),
                podcastId = podcastId,
                episodeGuid = guid,
                startedAt = startedAtMillis,
                listenedSec = listenedSec,
                completed = completed,
                device = "android",
            ),
        )
        log.d("history: %d s of %s", listenedSec, guid)
    }

    /**
     * What was listened to, by day in [zone], newest first: the days that the
     * latest [limit] stretches fill. Ask for more to go further back.
     */
    fun observeHistory(
        limit: Int,
        zone: ZoneId = ZoneId.systemDefault(),
    ): Flow<ListeningHistory> =
        // One more than asked for tells whether there is anything before them.
        combine(
            db.history().observeLatest(limit + 1),
            db.history().observeLatestEpisodes(limit + 1),
        ) { entries, rows ->
            val more = entries.size > limit
            ListeningHistory(
                days = ListeningDays.of(entries.take(limit).map(::stretch), zone, more),
                episodes = rows.associateBy { EpisodeRef(it.podcastId, it.guid) },
                more = more,
            )
        }

    /** Every stretch of listening there is, for the stats (`ListeningStats`), and the shows they are of. */
    fun observeHeard(): Flow<Heard> =
        combine(db.history().observeAll(), db.history().observeShows()) { entries, shows ->
            Heard(entries.map(::stretch), shows.associateBy { it.podcastId })
        }

    /**
     * When every show and playlist was last heard. [started] is the episode that began to
     * play last, which the history has only once it stops; null before there is one.
     */
    @OptIn(ExperimentalCoroutinesApi::class)
    fun observeLastHeard(started: Flow<ListeningStretch?>): Flow<LastHeard> =
        combine(
            db.history().observeShowsHeardAt(),
            db.history().observePlaylistsHeardAt(),
            started.flatMapLatest { stretch ->
                if (stretch == null) return@flatMapLatest flowOf(LastHeard())
                val (podcastId, guid) = stretch.episode
                db.playlists().observeHolding(podcastId, guid).map { holding ->
                    LastHeard(
                        shows = mapOf(podcastId to stretch.startedAt),
                        playlists = holding.associateWith { stretch.startedAt },
                    )
                }
            },
        ) { shows, playlists, now ->
            LastHeard(shows.associate { it.id to it.at }, playlists.associate { it.id to it.at }) + now
        }.distinctUntilChanged()

    private fun stretch(entry: HistoryEntity) =
        ListeningStretch(
            EpisodeRef(entry.podcastId, entry.episodeGuid),
            entry.startedAt,
            entry.listenedSec,
            entry.completed == true,
        )

    companion object {
        const val KIND_PROGRESS = "progress"
    }
}

/**
 * When the shows and the playlists were last heard, by id: when an episode of theirs was
 * last begun, in epoch milliseconds. It is what sorting by recents goes by (`LibrarySort`),
 * on every device alike, since it comes from the synced history.
 */
data class LastHeard(
    val shows: Map<String, Long> = emptyMap(),
    val playlists: Map<String, Long> = emptyMap(),
) {
    /** The later time of each. */
    operator fun plus(other: LastHeard) = LastHeard(later(shows, other.shows), later(playlists, other.playlists))

    private fun later(
        a: Map<String, Long>,
        b: Map<String, Long>,
    ) = a + b.mapValues { (id, at) -> maxOf(at, a[id] ?: at) }
}

/** All that was listened to, and the shows by id. */
data class Heard(
    val stretches: List<ListeningStretch>,
    val shows: Map<String, HeardShow>,
)

/** Days of listening, and what to show of the episodes in them. */
data class ListeningHistory(
    val days: List<ListeningDay>,
    val episodes: Map<EpisodeRef, EpisodeRow>,
    /** Whether there is listening from before these days. */
    val more: Boolean,
)
