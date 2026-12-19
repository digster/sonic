package io.github.digster.sonic.core.playback

import io.github.digster.sonic.core.model.EpisodeRef

/**
 * Continuous play's choice of what comes next: entries come off the front of Up
 * Next until one can play. One that cannot (its episode is gone from the
 * database, or it has no audio) is dropped rather than left to block the queue.
 *
 * Returns the entry and what [resolve] made of it, or null when the queue runs out.
 */
internal suspend fun <T : Any> takeNextPlayable(
    popNext: suspend () -> EpisodeRef?,
    resolve: suspend (EpisodeRef) -> T?,
): Pair<EpisodeRef, T>? {
    while (true) {
        val next = popNext() ?: return null
        val playable = resolve(next) ?: continue
        return next to playable
    }
}
