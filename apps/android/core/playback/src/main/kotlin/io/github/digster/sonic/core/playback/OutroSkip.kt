package io.github.digster.sonic.core.playback

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.Timeline
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.PlayerMessage
import io.github.digster.sonic.core.model.EpisodeTrim

/**
 * Notices when playing reaches the outro of the episode's show, and calls
 * [onReached] (fixtures/show-skips has the rules). ExoPlayer delivers a message
 * at a position only when playback gets there by playing, so a jump into the
 * outro, or over its start, does nothing. Used on the player's thread.
 */
@OptIn(UnstableApi::class)
internal class OutroSkip(
    private val player: ExoPlayer,
    private val onReached: () -> Unit,
) : Player.Listener {
    private var planned: PlayerMessage? = null

    /** The skips of the show playing now; a change counts from here on. */
    var trim = EpisodeTrim()
        set(value) {
            if (field == value) return
            field = value
            plan()
        }

    /** The length arrives, or is corrected, once the audio is read. */
    override fun onTimelineChanged(
        timeline: Timeline,
        reason: Int,
    ) = plan()

    override fun onMediaItemTransition(
        mediaItem: MediaItem?,
        reason: Int,
    ) = plan()

    private fun plan() {
        planned?.cancel()
        planned = null
        val durationSec = player.duration.takeIf { it != C.TIME_UNSET && it > 0 }?.div(1000)
        val startMs = (trim.outroStart(durationSec) ?: return) * 1000
        planned =
            player
                .createMessage { _, _ ->
                    // It took a moment to get here: the listener may have paused or jumped away.
                    if (player.isPlaying && player.currentPosition >= startMs - 1_000) onReached()
                }.setLooper(player.applicationLooper)
                .setPosition(startMs)
                .setDeleteAfterDelivery(false) // reached again after jumping back
                .send()
    }
}
