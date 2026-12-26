package io.github.digster.sonic.core.data

import androidx.room.withTransaction
import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.ProgressEntity
import io.github.digster.sonic.core.data.db.RemovalEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetchException
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.data.network.FetchResult
import io.github.digster.sonic.core.data.opml.Opml
import io.github.digster.sonic.core.data.opml.OpmlShow
import io.github.digster.sonic.core.data.sync.SyncRecords
import io.github.digster.sonic.core.data.transcripts.TranscriptReader
import io.github.digster.sonic.core.feed.Feed
import io.github.digster.sonic.core.feed.FeedReadException
import io.github.digster.sonic.core.feed.FeedReader
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.FeedAddress
import io.github.digster.sonic.core.model.ShowFolder
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import timber.log.Timber

/** The time source for change times, injectable so tests control it. */
fun interface Clock {
    fun nowMillis(): Long

    companion object {
        val SYSTEM = Clock { System.currentTimeMillis() }
    }
}

sealed interface SubscribeResult {
    data class Subscribed(
        val podcastId: String,
        val title: String?,
    ) : SubscribeResult

    data class AlreadyFollowed(
        val podcastId: String,
    ) : SubscribeResult

    data class Failed(
        val reason: String,
    ) : SubscribeResult
}

data class RefreshResult(
    val podcastId: String,
    /** Episodes this refresh saw for the first time, newest first (what automatic downloads pick from). */
    val newGuids: List<String> = emptyList(),
    /** Null when the refresh worked; otherwise why not. The library is never emptied by a failure. */
    val error: String? = null,
) {
    val newEpisodes: Int get() = newGuids.size
}

/** An episode a refresh found for the first time. */
data class NewEpisode(
    val guid: String,
    val title: String?,
    val publishedAt: Long?,
)

/** A show's new episodes from a refresh, with the show's own choices (null: as Settings say). */
data class NewEpisodes(
    val podcastId: String,
    val podcastTitle: String?,
    val notify: Boolean?,
    val autoDownload: String?,
    val episodes: List<NewEpisode>,
)

data class ImportResult(
    val subscribed: Int,
    val alreadyFollowed: Int,
    val failed: List<Pair<String, String>>,
)

/**
 * The library: followed shows and their episodes.
 *
 * Change times: following, unfollowing and a feed moving to a new address are
 * changes of the synced subscription record ([PodcastEntity.changedAt]). A
 * refresh that only updates titles, artwork or episodes is not: those are
 * caches, and if both devices stamped them they would overwrite each other.
 */
class LibraryRepository(
    private val db: SonicDatabase,
    private val fetcher: FeedFetcher,
    private val clock: Clock = Clock.SYSTEM,
) {
    private val log get() = Timber.tag("sonic.feed")

    fun observePodcasts(): Flow<List<PodcastEntity>> = db.podcasts().observeAll()

    /**
     * When each show was last updated, by its id: when the latest episode in its feed came out,
     * in epoch milliseconds. It is what sorting by recently updated goes by (`LibrarySort`). A
     * show without episodes is not in it.
     */
    fun observeLastUpdated(): Flow<Map<String, Long>> =
        db
            .episodes()
            .observeShowsUpdatedAt()
            .map { shows -> shows.associate { it.id to it.at } }
            .distinctUntilChanged()

    fun observePodcast(id: String): Flow<PodcastEntity?> = db.podcasts().observe(id)

    fun observeEpisodes(podcastId: String): Flow<List<EpisodeEntity>> = db.episodes().observeForPodcast(podcastId)

    fun observeProgress(podcastId: String): Flow<List<ProgressEntity>> = db.progress().observeForPodcast(podcastId)

    /** The keys of a show's saved episodes. */
    fun observeSavedKeys(podcastId: String): Flow<List<String>> = db.saved().observeKeys(podcastId)

    /** The keys of a show's episodes that are on the device. */
    fun observeDownloadedKeys(podcastId: String): Flow<List<String>> = db.downloads().observeDoneKeys(podcastId)

    /**
     * Episodes of followed shows from the last [days] days, newest first, for
     * Home's "New from your shows". The window starts when this is called; a
     * screen that asks again later gets a window that has moved on.
     */
    fun observeRecent(days: Long = RECENT_DAYS): Flow<List<EpisodeRow>> =
        db.episodes().observePublishedSince(clock.nowMillis() - days * DAY_MILLIS)

    fun observeInProgress(limit: Int = 20): Flow<List<EpisodeRow>> = db.episodes().observeInProgress(limit)

    /** Follows the feed at [input], which may lack a scheme or use feed://. */
    suspend fun subscribe(input: String): SubscribeResult {
        val (feed, fetched, feedUrl) =
            when (val read = readFeed(input, "subscribe")) {
                is FeedRead.Read -> read
                is FeedRead.Failed -> return SubscribeResult.Failed(read.reason)
            }
        val id = feed.id.value
        if (db.podcasts().get(id) != null) return SubscribeResult.AlreadyFollowed(id)
        val now = clock.nowMillis()
        db.withTransaction {
            db.podcasts().upsert(
                feed.toPodcast(id, feedUrl, subscribedAt = now, changedAt = now).copy(
                    etag = fetched.etag,
                    lastModified = fetched.lastModified,
                    lastRefreshAt = now,
                ),
            )
            db.removals().delete(KIND_SUBSCRIPTIONS, id) // following again outdates an earlier removal
            storeEpisodes(id, feed, now)
        }
        log.i("subscribed to %s (%s, %d episodes)", feed.title, id, feed.items.size)
        return SubscribeResult.Subscribed(id, feed.title)
    }

    /**
     * Reads the feed at [input] without following it, for a show's page before it
     * is followed (a search result). Nothing is stored.
     */
    suspend fun preview(input: String): PreviewResult =
        when (val read = readFeed(input, "preview")) {
            is FeedRead.Read -> PreviewResult.Preview(FeedPreview.of(read.feed, read.feedUrl))
            is FeedRead.Failed -> PreviewResult.Failed(read.reason)
        }

    /**
     * The same without its episodes: only the top of the feed is fetched. For naming
     * a show of which nothing but the address is known, as one that another recommends.
     */
    suspend fun previewHead(feedUrl: String): PreviewResult =
        try {
            val head = fetcher.fetchHead(feedUrl)
            PreviewResult.Preview(FeedPreview.of(FeedReader.read(head, feedUrl), feedUrl))
        } catch (error: FeedFetchException) {
            PreviewResult.Failed(error.message ?: "fetch failed")
        } catch (error: FeedReadException) {
            PreviewResult.Failed(error.kind)
        }

    /** A feed fetched and read, and the address to follow it at; or why it could not be. */
    private sealed interface FeedRead {
        data class Read(
            val feed: Feed,
            val fetched: FetchResult.Fetched,
            /** The address asked for, or the new one when the feed has moved for good. */
            val feedUrl: String,
        ) : FeedRead

        data class Failed(
            val reason: String,
        ) : FeedRead
    }

    /** Fetches and reads the feed at [input] (normalised as typed addresses are). */
    private suspend fun readFeed(
        input: String,
        purpose: String,
    ): FeedRead {
        val url = FeedAddress.normalise(input) ?: return FeedRead.Failed("That is not a web address.")
        val fetched =
            try {
                fetcher.fetch(url) as? FetchResult.Fetched
                    ?: return FeedRead.Failed("The server sent nothing to read.")
            } catch (error: FeedFetchException) {
                log.w(error, "%s: fetch failed for %s", purpose, url)
                return FeedRead.Failed("Could not download the feed: ${error.message}")
            }
        // A feed that has moved for good is followed at its new address.
        val feedUrl = if (fetched.movedPermanently) fetched.finalUrl else url
        return try {
            FeedRead.Read(FeedReader.read(fetched.bytes, feedUrl), fetched, feedUrl)
        } catch (error: FeedReadException) {
            log.w("%s: %s is not a feed (%s)", purpose, url, error.kind)
            FeedRead.Failed(
                if (error.kind ==
                    "not-rss"
                ) {
                    "That page is not a podcast feed."
                } else {
                    "The feed could not be read."
                },
            )
        }
    }

    /** Unfollows a show, leaving a removal marker so other devices unfollow it too. */
    suspend fun unsubscribe(podcastId: String) {
        val now = clock.nowMillis()
        db.withTransaction {
            db.podcasts().delete(podcastId)
            db.episodes().deleteForPodcast(podcastId) // progress and saves stay: they are the owner's
            db.transcripts().deleteForPodcast(podcastId)
            db.removals().upsert(RemovalEntity(KIND_SUBSCRIPTIONS, podcastId, removedAt = now))
        }
        log.i("unsubscribed from %s", podcastId)
    }

    /**
     * Re-reads one show's feed. Failures are recorded on the show; nothing is removed.
     *
     * The feed takes a while to arrive, and the show can change meanwhile (its
     * settings, its folder, a sync, unfollowing), so what is found is written over
     * the row as it is then ([updateShow]), not as it was when the request went out.
     */
    suspend fun refresh(podcastId: String): RefreshResult {
        val asked = db.podcasts().get(podcastId) ?: return RefreshResult(podcastId, error = NOT_FOLLOWED)
        val now = clock.nowMillis()
        val result =
            try {
                fetcher.fetch(asked.feedUrl, asked.etag, asked.lastModified)
            } catch (error: FeedFetchException) {
                return failed(asked, now, error.message ?: "fetch failed")
            }
        if (result !is FetchResult.Fetched) {
            val kept = updateShow(podcastId) { it.copy(lastRefreshAt = now, refreshError = null) }
            return if (kept) RefreshResult(podcastId) else RefreshResult(podcastId, error = NOT_FOLLOWED)
        }
        val feed =
            try {
                FeedReader.read(result.bytes, asked.feedUrl)
            } catch (error: FeedReadException) {
                return failed(asked, now, error.kind)
            }
        // A permanent redirect, or the feed's own itunes:new-feed-url, moves the show.
        val movedTo = (if (result.movedPermanently) result.finalUrl else null) ?: feed.newFeedUrl
        val newUrl = movedTo?.takeIf { it != asked.feedUrl }
        var added = emptyList<String>()
        val kept =
            db.withTransaction {
                val stored =
                    updateShow(podcastId) { show ->
                        show.withDetailsOf(feed).copy(
                            feedUrl = newUrl ?: show.feedUrl,
                            changedAt = if (newUrl != null) now else show.changedAt,
                            etag = result.etag,
                            lastModified = result.lastModified,
                            lastRefreshAt = now,
                            refreshError = null,
                        )
                    }
                if (stored) added = storeEpisodes(podcastId, feed, now)
                stored
            }
        if (!kept) return RefreshResult(podcastId, error = NOT_FOLLOWED)
        if (newUrl != null) log.i("%s moved to %s", asked.feedUrl, newUrl)
        log.d("refreshed %s: %d new", podcastId, added.size)
        return RefreshResult(podcastId, added)
    }

    /** Changes a followed show as it is in the database now; false when it is no longer followed. */
    private suspend fun updateShow(
        podcastId: String,
        change: (PodcastEntity) -> PodcastEntity,
    ): Boolean =
        db.withTransaction {
            val show = db.podcasts().get(podcastId) ?: return@withTransaction false
            db.podcasts().upsert(change(show))
            true
        }

    /** One episode as the library has it; null for an episode of a show not followed. */
    fun observeEpisode(ref: EpisodeRef): Flow<EpisodeEntity?> = db.episodes().observe(ref.podcastId, ref.guid)

    /**
     * Refreshes every followed show, [parallel] at a time: feeds live on
     * different servers, so waiting on one need not hold up the rest (the
     * background refresh has about ten minutes). Room serialises the writes.
     * Results come in the library's order.
     */
    suspend fun refreshAll(parallel: Int = 4): List<RefreshResult> =
        coroutineScope {
            val gate = Semaphore(parallel)
            db
                .podcasts()
                .all()
                .map { podcast -> async { gate.withPermit { refresh(podcast.id) } } }
                .awaitAll()
        }

    /**
     * What a set of refreshes found that is worth telling the listener about:
     * per show, the new episodes published at or after [publishedSince] (or
     * undated), newest first. The date rule keeps a publisher that re-keys its
     * back catalogue from looking like dozens of new episodes.
     */
    suspend fun newEpisodes(
        results: List<RefreshResult>,
        publishedSince: Long,
    ): List<NewEpisodes> =
        results
            .filter { it.error == null && it.newGuids.isNotEmpty() }
            .mapNotNull { result ->
                val podcast = db.podcasts().get(result.podcastId) ?: return@mapNotNull null
                val episodes =
                    result.newGuids
                        .mapNotNull { db.episodes().get(result.podcastId, it) }
                        .filter { it.publishedAt == null || it.publishedAt >= publishedSince }
                        .map { NewEpisode(it.guid, it.title, it.publishedAt) }
                if (episodes.isEmpty()) {
                    null
                } else {
                    NewEpisodes(podcast.id, podcast.title, podcast.notifyNewEpisodes, podcast.autoDownload, episodes)
                }
            }

    /**
     * Gives a show its own settings. A change stamps the subscription, so it
     * reaches other devices; the same settings again are no change.
     */
    suspend fun setShowSettings(
        podcastId: String,
        settings: ShowSettings,
    ) = db.withTransaction {
        val podcast = db.podcasts().get(podcastId) ?: return@withTransaction
        val wanted = settings.normalised()
        if (ShowSettings(podcast) == wanted) return@withTransaction
        db.podcasts().upsert(
            podcast.copy(
                playbackSpeed = wanted.playbackSpeed,
                skipIntroSec = wanted.skipIntroSec,
                skipOutroSec = wanted.skipOutroSec,
                autoDownload = wanted.autoDownload,
                notifyNewEpisodes = wanted.notifyNewEpisodes,
                extrasJson = SyncRecords.withSkipChapters(podcast.extrasJson, wanted.skipChapters),
                changedAt = clock.nowMillis(),
            ),
        )
    }

    /** Which chapters a show skips; its other settings stay as they are. */
    suspend fun setSkipChapters(
        podcastId: String,
        rules: List<String>,
    ) = db.withTransaction {
        val podcast = db.podcasts().get(podcastId) ?: return@withTransaction
        setShowSettings(podcastId, ShowSettings(podcast).copy(skipChapters = rules))
    }

    /**
     * Remembers a speed chosen in the player for a show that has its own.
     * False when it has none: the speed is then the general one's to remember.
     */
    suspend fun setOwnSpeed(
        podcastId: String,
        speed: Double,
    ): Boolean =
        db.withTransaction {
            val podcast = db.podcasts().get(podcastId)
            if (podcast?.playbackSpeed == null) return@withTransaction false
            setShowSettings(podcastId, ShowSettings(podcast).copy(playbackSpeed = speed))
            true
        }

    /**
     * Puts shows in the folder called [name], or in none (null). A name that reads
     * as a folder already there means that one ([ShowFolder]). Returns the name
     * used; null when [name] is null or no name, and then a name that is no name
     * changes nothing.
     */
    suspend fun moveToFolder(
        podcastIds: Collection<String>,
        name: String?,
    ): String? =
        db.withTransaction {
            val shows = db.podcasts().all()
            val folder = name?.let { ShowFolder.named(it, shows.mapNotNull(PodcastEntity::folder)) }
            if (name != null && folder == null) return@withTransaction null
            putInFolder(shows.filter { it.id in podcastIds }, folder)
            folder
        }

    /**
     * Makes the folder called [name] hold exactly [members]: a new one, or the one
     * called [original], renamed when the names differ. A name that reads as
     * another folder joins it, whose shows stay. With no members the folder is
     * gone, as an empty one is none. Returns the name used, null for no name.
     */
    suspend fun saveFolder(
        original: String?,
        name: String,
        members: Set<String>,
    ): String? =
        db.withTransaction {
            val shows = db.podcasts().all()
            // Its own name is no other folder: "news" can become "News".
            val others = shows.mapNotNull(PodcastEntity::folder).filter { it != original }
            val folder = ShowFolder.named(name, others) ?: return@withTransaction null
            putInFolder(shows.filter { it.folder == original && original != null && it.id !in members }, null)
            putInFolder(shows.filter { it.id in members }, folder)
            folder
        }

    /** Takes every show out of a folder, which ends it. The shows stay followed. */
    suspend fun removeFolder(name: String) =
        db.withTransaction { putInFolder(db.podcasts().all().filter { it.folder == name }, null) }

    /** A show's folder syncs with its subscription, so moving stamps it; staying where it is does not. */
    private suspend fun putInFolder(
        shows: List<PodcastEntity>,
        folder: String?,
    ) {
        val now = clock.nowMillis()
        shows.filter { it.folder != folder }.forEach { show ->
            db.podcasts().upsert(show.copy(folder = folder, changedAt = now))
        }
    }

    /**
     * Stamps every followed show as changed now. When Drive's list would unfollow
     * them all and the owner chooses to keep them, this makes this device's
     * records the newest, so the next sync keeps them here and puts them back on Drive.
     */
    suspend fun restampSubscriptions() =
        db.withTransaction {
            val now = clock.nowMillis()
            db.podcasts().all().forEach { db.podcasts().upsert(it.copy(changedAt = now)) }
        }

    /** Follows every show in an OPML file; one that fails does not stop the others. */
    suspend fun importOpml(data: ByteArray): ImportResult {
        var subscribed = 0
        var already = 0
        val failed = mutableListOf<Pair<String, String>>()
        for (outline in Opml.read(data)) {
            when (val result = subscribe(outline.feedUrl)) {
                is SubscribeResult.Subscribed -> subscribed++
                is SubscribeResult.AlreadyFollowed -> already++
                is SubscribeResult.Failed -> failed += (outline.title ?: outline.feedUrl) to result.reason
            }
        }
        return ImportResult(subscribed, already, failed)
    }

    /** The followed shows as an OPML list, private feeds' keys included. */
    suspend fun exportOpml(): String {
        val shows = db.podcasts().all()
        log.i("OPML export: %d shows", shows.size)
        return Opml.write(shows.map { OpmlShow(it.feedUrl, it.title, it.link, it.folder) }, clock.nowMillis())
    }

    private suspend fun failed(
        podcast: PodcastEntity,
        now: Long,
        reason: String,
    ): RefreshResult {
        log.w("refresh of %s failed: %s", podcast.feedUrl, reason)
        val kept = updateShow(podcast.id) { it.copy(lastRefreshAt = now, refreshError = reason) }
        return RefreshResult(podcast.id, error = if (kept) reason else NOT_FOLLOWED)
    }

    /**
     * Stores the feed's episodes: new ones get [now] as their first-seen time,
     * known ones keep theirs, and ones no longer in the feed stay but are marked.
     * Returns the keys of the new ones, newest first (undated ones last, in feed order).
     */
    private suspend fun storeEpisodes(
        podcastId: String,
        feed: Feed,
        now: Long,
    ): List<String> {
        val firstSeen = db.episodes().firstSeen(podcastId).associate { it.guid to it.firstSeenAt }
        db.episodes().markAllOutOfFeed(podcastId)
        db.episodes().upsert(
            feed.items.map { item ->
                EpisodeEntity(
                    podcastId = podcastId,
                    guid = item.key,
                    title = item.title,
                    publishedAt = item.publishedAt?.toEpochMilli(),
                    enclosureUrl = item.enclosure?.url,
                    enclosureType = item.enclosure?.type,
                    enclosureLength = item.enclosure?.length,
                    durationSec = item.durationSec,
                    season = item.season,
                    episode = item.episode,
                    episodeType = item.episodeType,
                    explicit = item.explicit,
                    link = item.link,
                    imageUrl = item.imageUrl,
                    description = item.description,
                    chaptersUrl = item.chaptersUrl,
                    transcriptUrl = TranscriptReader.choose(item.transcripts),
                    firstSeenAt = firstSeen[item.key] ?: now,
                    inFeed = true,
                    creditsJson = Credits(item.people, item.funding).encode(),
                )
            },
        )
        return feed.items
            .filter { it.key !in firstSeen }
            .sortedByDescending { it.publishedAt }
            .map { it.key }
    }

    companion object {
        /** The Drive file whose removal markers unfollowed shows leave. */
        const val KIND_SUBSCRIPTIONS = "subscriptions"

        /** How far back Home's "New from your shows" looks, in days. */
        const val RECENT_DAYS = 30L

        private const val DAY_MILLIS = 24L * 60 * 60 * 1000

        /** Why a refresh of a show that is not (or no longer) in the library came to nothing. */
        private const val NOT_FOLLOWED = "not followed"
    }
}

/** A newly followed show, from its feed. */
private fun Feed.toPodcast(
    id: String,
    feedUrl: String,
    subscribedAt: Long,
    changedAt: Long,
) = PodcastEntity(
    id = id,
    feedUrl = feedUrl,
    title = title,
    author = author,
    description = description,
    imageUrl = imageUrl,
    link = link,
    language = language,
    explicit = explicit,
    type = type,
    subscribedAt = subscribedAt,
    changedAt = changedAt,
    creditsJson = Credits(people, funding, podroll).encode(),
)

/** The show with what its feed says about it; everything the listener chose stays. */
private fun PodcastEntity.withDetailsOf(feed: Feed) =
    copy(
        title = feed.title,
        author = feed.author,
        description = feed.description,
        imageUrl = feed.imageUrl,
        link = feed.link,
        language = feed.language,
        explicit = feed.explicit,
        type = feed.type,
        creditsJson = Credits(feed.people, feed.funding, feed.podroll).encode(),
    )
