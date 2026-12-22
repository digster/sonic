package io.github.digster.sonic.core.playback

import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** Where the recorder writes; the app's [io.github.digster.sonic.core.data.ListeningRepository]. */
interface ListeningSink {
    suspend fun saveProgress(
        ref: EpisodeRef,
        positionSec: Long,
        durationSec: Long?,
        played: Boolean,
    )

    suspend fun recordListening(
        ref: EpisodeRef,
        startedAtMillis: Long,
        listenedSec: Long,
        completed: Boolean,
    )
}

/**
 * Turns what the player does into listening state (plan: "Listening history
 * recorded from the first build").
 *
 * - The position is saved every tick while playing, on pause, on a seek, and
 *   before an episode still playing is replaced, so the other device can resume
 *   within seconds.
 * - An episode that plays to its end is marked played, its position reset.
 * - Each stretch from play to pause (or end, or replacement) becomes one
 *   history entry of the real time listened, if it lasted [minimumStretchSec].
 *
 * Pure Kotlin with no player types: the service passes positions in, so the
 * rules are tested without Media3. Calls are serialised, as the service fires
 * them from player callbacks in order.
 */
class PlaybackRecorder(
    private val sink: ListeningSink,
    private val nowMillis: () -> Long,
    private val minimumStretchSec: Long = 10,
) {
    private val mutex = Mutex()
    private var current: EpisodeRef? = null
    private var stretchStartedAt: Long? = null
    private var endedCurrent = false

    val episode: EpisodeRef? get() = current

    /** A new episode became current. */
    suspend fun started(ref: EpisodeRef) =
        mutex.withLock {
            current = ref
            stretchStartedAt = null
            endedCurrent = false
        }

    /** The player started or stopped producing sound (not at the end of the episode). */
    suspend fun playingChanged(
        isPlaying: Boolean,
        positionMs: Long,
        durationMs: Long?,
    ) = mutex.withLock {
        val ref = current ?: return@withLock
        if (isPlaying) {
            if (stretchStartedAt == null) stretchStartedAt = nowMillis()
            endedCurrent = false // played again after its end
        } else if (!endedCurrent) {
            // The stop that follows the end (at an outro, say) must not make a played episode unplayed.
            closeStretch(ref, completed = false)
            save(ref, positionMs, durationMs, played = false)
        }
    }

    /** Called periodically while playing. */
    suspend fun tick(
        positionMs: Long,
        durationMs: Long?,
    ) = mutex.withLock {
        val ref = current ?: return@withLock
        if (stretchStartedAt != null) save(ref, positionMs, durationMs, played = false)
    }

    /**
     * The listener jumped: a skip, the scrubber, a chapter. Saved at once,
     * because while paused no tick or pause follows, and a jump made just
     * before leaving would otherwise be lost (found on the phone's first run).
     * An episode that ended stays played until it plays again.
     */
    suspend fun seeked(
        positionMs: Long,
        durationMs: Long?,
    ) = mutex.withLock {
        val ref = current ?: return@withLock
        if (!endedCurrent) save(ref, positionMs, durationMs, played = false)
    }

    /** The current episode played to its end. Safe to call twice. */
    suspend fun ended(durationMs: Long?) =
        mutex.withLock {
            val ref = current ?: return@withLock
            if (endedCurrent) return@withLock
            endedCurrent = true
            closeStretch(ref, completed = true)
            sink.saveProgress(ref, positionSec = 0, durationSec = durationMs?.div(1000), played = true)
        }

    /**
     * The current episode is about to be replaced, or playback is shutting down.
     *
     * Only an open stretch has a place left to save: pausing and seeking saved
     * theirs at once. An episode that only sat here paused must save nothing. Its
     * place may be older than one sync has brought since, and saving it, with
     * the time of now, would put it over the newer one on every device.
     */
    suspend fun leaving(
        positionMs: Long,
        durationMs: Long?,
    ) = mutex.withLock {
        val ref = current ?: return@withLock
        val wasPlaying = stretchStartedAt != null
        closeStretch(ref, completed = false)
        if (wasPlaying && !endedCurrent) save(ref, positionMs, durationMs, played = false)
        current = null
    }

    /** Returns once every write asked for so far is made. */
    suspend fun settle() = mutex.withLock {}

    private suspend fun closeStretch(
        ref: EpisodeRef,
        completed: Boolean,
    ) {
        val started = stretchStartedAt ?: return
        stretchStartedAt = null
        val listened = (nowMillis() - started) / 1000
        if (listened >= minimumStretchSec) sink.recordListening(ref, started, listened, completed)
    }

    private suspend fun save(
        ref: EpisodeRef,
        positionMs: Long,
        durationMs: Long?,
        played: Boolean,
    ) = sink.saveProgress(ref, positionMs.coerceAtLeast(0) / 1000, durationMs?.div(1000), played)
}
