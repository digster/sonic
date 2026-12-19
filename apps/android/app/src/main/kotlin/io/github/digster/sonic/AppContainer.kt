package io.github.digster.sonic

import android.content.Context
import android.os.Environment
import androidx.work.WorkManager
import io.github.digster.sonic.battery.BackgroundAccess
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.PlaylistRepository
import io.github.digster.sonic.core.data.QueueRepository
import io.github.digster.sonic.core.data.SavedRepository
import io.github.digster.sonic.core.data.chapters.ChaptersRepository
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.download.DownloadRepository
import io.github.digster.sonic.core.data.download.EpisodeDownloader
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.playback.PlaybackEnvironment
import io.github.digster.sonic.core.playback.PlayerConnection
import io.github.digster.sonic.core.playback.SkipLengths
import io.github.digster.sonic.download.DownloadEnvironment
import io.github.digster.sonic.download.Downloads
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.refresh.NewEpisodeNotifier
import io.github.digster.sonic.refresh.RefreshScheduler
import io.github.digster.sonic.refresh.Refresher
import io.github.digster.sonic.settings.SettingsRepository
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.distinctUntilChanged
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
    val library: LibraryRepository by lazy { LibraryRepository(database, feedFetcher) }
    val listening: ListeningRepository by lazy { ListeningRepository(database, downloads = downloadRepository) }
    val queue: QueueRepository by lazy { QueueRepository(database) }
    val chapters: ChaptersRepository by lazy { ChaptersRepository(database) }
    val playlists: PlaylistRepository by lazy { PlaylistRepository(database) }
    val saved: SavedRepository by lazy { SavedRepository(database) }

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
        Refresher(library, settings, afterRefresh = downloads::afterRefresh, notify = {
            found,
            byDefault,
            ->
            notifier.notify(found, byDefault)
        })
    }

    val refreshScheduler: RefreshScheduler by lazy { RefreshScheduler({ WorkManager.getInstance(context) }, settings) }

    /** What the playback service needs (it runs in this process and asks the application). */
    val playbackEnvironment: PlaybackEnvironment by lazy {
        PlaybackEnvironment(
            listening,
            queue,
            chapters,
            skipLengths =
                settings.settings
                    .map {
                        SkipLengths(
                            it.skipBackSec,
                            it.skipForwardSec,
                        )
                    }.distinctUntilChanged(),
        )
    }

    /** The screens' handle on the playback service; connected while the activity is started. */
    val player: PlayerConnection by lazy { PlayerConnection(context) }
}
