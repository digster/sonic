package io.github.digster.sonic.core.playback

import io.github.digster.sonic.core.data.ListeningRepository

/**
 * What the playback service needs from the app. The application object provides
 * it, so this module does not depend on the app module.
 */
class PlaybackEnvironment(
    val listening: ListeningRepository,
) {
    /** Implemented by the Application. */
    interface Provider {
        val playbackEnvironment: PlaybackEnvironment
    }
}
