package io.github.digster.sonic

import android.content.Context
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.PlaylistRepository
import io.github.digster.sonic.core.data.QueueRepository
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.playback.PlaybackEnvironment
import io.github.digster.sonic.core.playback.PlayerConnection
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob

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
     * next" from a sheet that closes at once. Lives as long as the process.
     */
    val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    val database: SonicDatabase by lazy { SonicDatabase.create(context) }
    val feedFetcher: FeedFetcher by lazy { FeedFetcher() }
    val library: LibraryRepository by lazy { LibraryRepository(database, feedFetcher) }
    val listening: ListeningRepository by lazy { ListeningRepository(database) }
    val queue: QueueRepository by lazy { QueueRepository(database) }
    val playlists: PlaylistRepository by lazy { PlaylistRepository(database) }

    /** What the playback service needs (it runs in this process and asks the application). */
    val playbackEnvironment: PlaybackEnvironment by lazy { PlaybackEnvironment(listening, queue) }

    /** The screens' handle on the playback service; connected while the activity is started. */
    val player: PlayerConnection by lazy { PlayerConnection(context) }
}
