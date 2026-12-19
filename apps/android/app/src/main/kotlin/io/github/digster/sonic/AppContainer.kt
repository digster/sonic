package io.github.digster.sonic

import android.content.Context
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.playback.PlaybackEnvironment
import io.github.digster.sonic.core.playback.PlayerConnection

/**
 * The app's long-lived objects, built once per process. Wiring by hand keeps the
 * graph visible in one place; a dependency-injection framework would add a code
 * generator for a handful of classes.
 */
class AppContainer(
    private val context: Context,
) {
    val database: SonicDatabase by lazy { SonicDatabase.create(context) }
    val feedFetcher: FeedFetcher by lazy { FeedFetcher() }
    val library: LibraryRepository by lazy { LibraryRepository(database, feedFetcher) }
    val listening: ListeningRepository by lazy { ListeningRepository(database) }

    /** What the playback service needs (it runs in this process and asks the application). */
    val playbackEnvironment: PlaybackEnvironment by lazy { PlaybackEnvironment(listening) }

    /** The screens' handle on the playback service; connected while the activity is started. */
    val player: PlayerConnection by lazy { PlayerConnection(context) }
}
