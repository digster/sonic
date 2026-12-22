package io.github.digster.sonic.core.playback

import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi

/** How far the skip buttons jump (plan: "configurable skips"). */
data class SkipLengths(
    val backSec: Int = 15,
    val forwardSec: Int = 30,
)

/**
 * The player as the media session sees it, with skips of [lengths] seconds, and
 * starting an episode over from [startMs]: the end of its show's intro.
 * ExoPlayer fixes its skip lengths when it is built; wrapping it lets a change
 * in Settings apply at once, to the app's buttons, the notification, the lock
 * screen and headset or car controls alike.
 */
@OptIn(UnstableApi::class)
internal class SkippingPlayer(
    player: Player,
    private val startMs: () -> Long = { 0 },
    private val lengths: () -> SkipLengths,
) : ForwardingPlayer(player) {
    /** What the session does when Play is pressed on an episode that has ended. */
    override fun seekToDefaultPosition() {
        val start = startMs()
        if (start > 0) seekTo(start) else super.seekToDefaultPosition()
    }

    override fun seekBack() = seekTo((currentPosition - getSeekBackIncrement()).coerceAtLeast(0))

    override fun seekForward() {
        val target = currentPosition + getSeekForwardIncrement()
        val duration = duration
        seekTo(if (duration == C.TIME_UNSET) target else target.coerceAtMost(duration))
    }

    override fun getSeekBackIncrement(): Long = lengths().backSec * 1000L

    override fun getSeekForwardIncrement(): Long = lengths().forwardSec * 1000L
}
