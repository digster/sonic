package io.github.digster.sonic

import android.content.Context
import android.os.Environment
import androidx.work.WorkManager
import io.github.digster.sonic.battery.BackgroundAccess
import io.github.digster.sonic.core.data.BookmarkRepository
import io.github.digster.sonic.core.data.DigestRepository
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.PlaylistRepository
import io.github.digster.sonic.core.data.QueueRepository
import io.github.digster.sonic.core.data.SavedRepository
import io.github.digster.sonic.core.data.ShowSettings
import io.github.digster.sonic.core.data.chapters.ChaptersRepository
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.download.DownloadRepository
import io.github.digster.sonic.core.data.download.EpisodeDownloader
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.data.search.LibrarySearch
import io.github.digster.sonic.core.data.sync.CorrectedClock
import io.github.digster.sonic.core.data.sync.DriveSync
import io.github.digster.sonic.core.data.sync.LocalSyncData
import io.github.digster.sonic.core.data.sync.SyncCache
import io.github.digster.sonic.core.data.transcripts.TranscriptRepository
import io.github.digster.sonic.core.directory.ShowFinder
import io.github.digster.sonic.core.drive.DriveRestClient
import io.github.digster.sonic.core.playback.CastSpeakers
import io.github.digster.sonic.core.playback.ClipMaker
import io.github.digster.sonic.core.playback.PlaybackEnvironment
import io.github.digster.sonic.core.playback.PlayerConnection
import io.github.digster.sonic.core.playback.SkipLengths
import io.github.digster.sonic.core.playback.Speakers
import io.github.digster.sonic.core.playback.TransformerClipMaker
import io.github.digster.sonic.download.DownloadEnvironment
import io.github.digster.sonic.download.Downloads
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.refresh.NewEpisodeNotifier
import io.github.digster.sonic.refresh.RefreshScheduler
import io.github.digster.sonic.refresh.Refresher
import io.github.digster.sonic.search.ShowSearch
import io.github.digster.sonic.settings.SettingsRepository
import io.github.digster.sonic.sync.DriveAccess
import io.github.digster.sonic.sync.GoogleDriveAccess
import io.github.digster.sonic.sync.SyncCoordinator
import io.github.digster.sonic.sync.SyncStore
import io.github.digster.sonic.sync.SyncWorker
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.emitAll
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.map
import java.io.File

/**
 * The app's long-lived objects, built once per process. Wiring by hand keeps the
 * graph visible in one place; a dependency-injection framework would add a code
 * generator for a handful of classes.
 */
class AppContainer(
    private val context: Context,
) {
    /**
     * For writes a screen starts but must not cancel by closing, such as "Play
     * next" from a sheet that closes at once, and for the downloads' upkeep.
     * Lives as long as the process. A failure is logged, not thrown: one failed
     * background write (a full disk, say) should not take the player down with it.
     */
    val scope: CoroutineScope =
        CoroutineScope(
            SupervisorJob() +
                Dispatchers.IO +
                CoroutineExceptionHandler { _, error -> LogCategory.APP.log.e(error, "background work failed") },
        )

    val database: SonicDatabase by lazy { SonicDatabase.create(context) }
    val feedFetcher: FeedFetcher by lazy { FeedFetcher() }

    /** Stamps every synced change; Drive sync moves it forward if this device's clock runs behind Google's. */
    val clock: CorrectedClock = CorrectedClock()

    val library: LibraryRepository by lazy { LibraryRepository(database, feedFetcher, clock) }

    /** Search: the iTunes directory (in this device's storefront) and Spotify's pages; follows through [library]. */
    val search: ShowSearch by lazy {
        val finder = ShowFinder()
        ShowSearch(finder::find, library::subscribe, library.observePodcasts(), scope)
    }

    /** Searches the library; one for each search page, as what it keeps in memory goes with the page. */
    fun librarySearch(): LibrarySearch = LibrarySearch(database)

    val listening: ListeningRepository by lazy { ListeningRepository(database, clock, downloads = downloadRepository) }
    val queue: QueueRepository by lazy { QueueRepository(database) }
    val chapters: ChaptersRepository by lazy { ChaptersRepository(database) }
    val transcripts: TranscriptRepository by lazy {
        TranscriptRepository(database, fetchMade = { ref -> sync.madeTranscript(ref) })
    }

    /** What the Mac made of episodes by listening to them. */
    val digests: DigestRepository by lazy { DigestRepository(database) }
    val playlists: PlaylistRepository by lazy { PlaylistRepository(database, clock) }
    val saved: SavedRepository by lazy { SavedRepository(database, clock) }
    val bookmarks: BookmarkRepository by lazy { BookmarkRepository(database, clock) }

    val settings: SettingsRepository by lazy { SettingsRepository.create(context) }

    /**
     * Downloaded audio goes in the app's own folder on shared storage
     * (Android/data/<app>/files/Podcasts): no permission, removed with the app.
     * Internal storage stands in when shared storage is not mounted.
     */
    val downloadRepository: DownloadRepository by lazy {
        val directory =
            context.getExternalFilesDir(Environment.DIRECTORY_PODCASTS) ?: File(context.filesDir, "Podcasts")
        DownloadRepository(database, directory)
    }

    /** WorkManager is looked up on first use, so a process that never downloads never starts it. */
    val downloads: Downloads by lazy { Downloads({ WorkManager.getInstance(context) }, downloadRepository, settings) }

    /** What download jobs need (they run in this process and ask the application). */
    val downloadEnvironment: DownloadEnvironment by lazy {
        object : DownloadEnvironment {
            override val repository = downloadRepository
            override val downloader = EpisodeDownloader()
        }
    }

    val notifier: NewEpisodeNotifier by lazy { NewEpisodeNotifier(context) }

    /** Android's battery exemption and Samsung's sleeping apps, read and opened from Settings and Home. */
    val backgroundAccess: BackgroundAccess by lazy { BackgroundAccess(context) }

    /** Every check for new episodes goes through here: pulls, opening the app and the background job. */
    val refresher: Refresher by lazy {
        Refresher(
            library,
            settings,
            afterRefresh = downloads::afterRefresh,
            notify = { found, byDefault -> notifier.notify(found, byDefault) },
            beforeRefresh = { trigger ->
                // Opening the app syncs on its own (MainActivity), before deciding whether to refresh.
                if (trigger != Refresher.Trigger.APP_OPEN) sync.sync(SyncCoordinator.Trigger.REFRESH)
            },
        )
    }

    /** Google's permission for Drive, through Play services. */
    val driveAccess: DriveAccess by lazy { GoogleDriveAccess(context) { syncStore.current().account } }

    val syncStore: SyncStore by lazy { SyncStore.create(context) }

    /** Drive sync: the engine, with its cache in storage that is never backed up. */
    val sync: SyncCoordinator by lazy {
        val drive = DriveRestClient(driveAccess)
        val local = LocalSyncData(database)
        val cache = SyncCache(File(context.noBackupFilesDir, "drive-sync"))
        SyncCoordinator(
            engine = DriveSync(local, drive, cache, clock, "sonic-android/${BuildConfig.VERSION_NAME}"),
            drive = drive,
            access = driveAccess,
            local = local,
            store = syncStore,
            cache = cache,
            clock = clock,
            scope = scope,
            // Read one at a time: a first connect can bring a whole library, and these are not urgent.
            refreshShows = { ids -> ids.forEach { library.refresh(it) } },
            keepAllShows = library::restampSubscriptions,
            scheduleSync = { SyncWorker.schedule(WorkManager.getInstance(context)) },
        )
    }

    val refreshScheduler: RefreshScheduler by lazy { RefreshScheduler({ WorkManager.getInstance(context) }, settings) }

    /**
     * Keeps a speed chosen in the player while an episode of [podcastId] plays:
     * for that show when it has a speed of its own, else for every show that has none.
     */
    suspend fun rememberSpeed(
        podcastId: String?,
        speed: Float,
    ) {
        val chosen = ShowSettings.speedOnTenth(speed.toDouble())
        if (podcastId == null || !library.setOwnSpeed(podcastId, chosen)) settings.setPlaybackSpeed(chosen)
    }

    val clips: ClipMaker by lazy { TransformerClipMaker(context) }

    /** Google Cast; it looks for speakers only while they are shown. */
    val speakers: Speakers by lazy { CastSpeakers(context) }

    /** What the playback service needs (it runs in this process and asks the application). */
    val playbackEnvironment: PlaybackEnvironment by lazy {
        PlaybackEnvironment(
            listening,
            queue,
            chapters,
            digests,
            skipLengths =
                settings.settings
                    .map {
                        SkipLengths(
                            it.skipBackSec,
                            it.skipForwardSec,
                        )
                    }.distinctUntilChanged(),
            // Built when the player first listens, not with the environment.
            synced = flow { emitAll(sync.synced) },
            speed = settings.settings.map { it.playbackSpeed }.distinctUntilChanged(),
            sound = settings.settings.map { it.sound }.distinctUntilChanged(),
            skipsAds = settings.settings.map { it.skipAds }.distinctUntilChanged(),
            speakers = speakers,
        )
    }

    /** The screens' handle on the playback service; connected while the activity is started. */
    val player: PlayerConnection by lazy { PlayerConnection(context) }
}
