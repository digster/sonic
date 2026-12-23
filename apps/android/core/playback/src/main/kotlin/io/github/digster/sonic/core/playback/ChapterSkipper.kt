package io.github.digster.sonic.core.playback

import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.PlayerMessage
import io.github.digster.sonic.core.model.ChapterSkips

/**
 * Leaves out the chapters that the show's rules skip (fixtures/chapter-skips): when
 * playing reaches one, or an episode starts by itself inside one. A place the
 * listener asked for is kept, inside such a chapter too, which then plays to its end.
 * Used on the player's thread.
 */
@OptIn(UnstableApi::class)
internal class ChapterSkipper(
    private val player: ExoPlayer,
    /** Where the show's outro begins, in milliseconds; null without one. */
    private val outroStartMs: () -> Long?,
    /** Whether playing stops at this place anyway: the sleep timer, at the end of a chapter. */
    private val stopsAt: (positionMs: Long) -> Boolean,
    /** There is nothing left to play of the episode. */
    private val onFinish: () -> Unit,
) : Player.Listener {
    private val planned = mutableListOf<PlayerMessage>()

    /** Where the listener last asked to be; null while the episode goes its own way. */
    private var askedMs: Long? = null

    /** Where this just sent the player, until the player reports the jump. */
    private var movingTo: Long? = null

    /** The place the next episode is asked to start at; null when it starts by itself. */
    var nextStartsAt: Long? = null

    /** What is skipped of the episode in the player; a change counts from here on. */
    var skips = ChapterSkips.NONE
        set(value) {
            if (field == value) return
            field = value
            plan()
            leave()
        }

    override fun onMediaItemTransition(
        mediaItem: MediaItem?,
        reason: Int,
    ) {
        askedMs = nextStartsAt
        nextStartsAt = null
        plan()
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) = leave()

    /** The player has jumped to [positionMs]; [byListener] unless sync moved it there. */
    fun jumped(
        positionMs: Long,
        byListener: Boolean,
    ) {
        val own = movingTo == positionMs
        movingTo = null
        if (!own) askedMs = positionMs.takeIf { byListener }
    }

    /** Moves the player without that being the listener's wish: it may be moved on from there. */
    fun moveTo(positionMs: Long) {
        movingTo = positionMs
        askedMs = null
        player.seekTo(positionMs)
    }

    private fun plan() {
        planned.forEach { it.cancel() }
        planned.clear()
        skips.ranges.mapTo(planned) { range ->
            player
                .createMessage { _, _ -> skip(range, reached = true) }
                .setLooper(player.applicationLooper)
                .setPosition(range.startMs)
                .setDeleteAfterDelivery(false) // reached again after jumping back
                .send()
        }
    }

    /** Out of the range the player is in, if it is in one that nobody asked for. */
    private fun leave() {
        skips.at(player.currentPosition)?.let { skip(it, reached = false) }
    }

    private fun skip(
        range: ChapterSkips.Range,
        reached: Boolean,
    ) {
        // A message takes a moment to get here: the listener may have paused or jumped away.
        val position = player.currentPosition
        if (!player.isPlaying || position < range.startMs - 1_000 ||
            (range.endMs != null && position >= range.endMs!!)
        ) {
            return
        }
        if (askedMs?.let { it in range } == true || stopsAt(range.startMs)) return
        val end = range.endMs
        // An end inside the outro is the episode's, which begins there.
        val isLast = end == null || outroStartMs()?.let { end >= it } == true
        when {
            end != null && !isLast -> moveTo(end)

            reached -> onFinish()

            // Left in here and opened again: it plays on, as nothing comes after it.
            else -> askedMs = position
        }
    }
}
