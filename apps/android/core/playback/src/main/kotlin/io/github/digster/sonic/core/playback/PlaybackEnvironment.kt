package io.github.digster.sonic.core.playback

import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.QueueRepository

/**
 * What the playback service needs from the app. The application object provides
 * it, so this module does not depend on the app module.
 */
class PlaybackEnvironment(
    val listening: ListeningRepository,
    val queue: QueueRepository,
) {
    /** Implemented by the Application. */
    interface Provider {
        val playbackEnvironment: PlaybackEnvironment
    }
}
