package io.github.digster.sonic.core.playback

import androidx.annotation.OptIn
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * Says when playing reaches a place in the episode: an outro, a chapter to skip.
 * Reached means by playing: jumping over a place does not count, and one that is
 * jumped back from is reached again.
 */
internal interface Places {
    /** Calls [onReached] on the player's thread each time, until the result is cancelled. */
    fun on(
        positionMs: Long,
        onReached: () -> Unit,
    ): Plan

    fun interface Plan {
        fun cancel()
    }
}

/** The phone's player knows by itself, to the sample. */
@OptIn(UnstableApi::class)
internal class PhonePlaces(
    private val player: ExoPlayer,
) : Places {
    override fun on(
        positionMs: Long,
        onReached: () -> Unit,
    ): Places.Plan {
        val message =
            player
                .createMessage { _, _ -> onReached() }
                .setLooper(player.applicationLooper)
                .setPosition(positionMs)
                .setDeleteAfterDelivery(false) // reached again after jumping back
                .send()
        return Places.Plan { message.cancel() }
    }
}

/**
 * A speaker only says where it is, so this looks, twice a second: what is to be
 * skipped is heard for that long at most, and for the time the speaker takes to jump.
 */
internal class SpeakerPlaces(
    private val player: Player,
    private val scope: CoroutineScope,
) : Places,
    Player.Listener {
    private class Planned(
        val positionMs: Long,
        val onReached: () -> Unit,
    )

    private val planned = mutableListOf<Planned>()

    /** Up to here it has been looked at. */
    private var seenMs = 0L
    private var looking: Job? = null

    override fun on(
        positionMs: Long,
        onReached: () -> Unit,
    ): Places.Plan {
        val one = Planned(positionMs, onReached)
        planned += one
        return Places.Plan { planned -= one }
    }

    override fun onIsPlayingChanged(isPlaying: Boolean) {
        looking?.cancel()
        if (!isPlaying) return
        // From this very place on, itself included: an episode can start where a skip does.
        seenMs = player.currentPosition - 1
        looking =
            scope.launch {
                while (isActive) {
                    look()
                    delay(LOOK_MS)
                }
            }
    }

    /** A jump, whoever made it: nothing in between was played. */
    override fun onPositionDiscontinuity(
        oldPosition: Player.PositionInfo,
        newPosition: Player.PositionInfo,
        reason: Int,
    ) {
        seenMs = newPosition.positionMs - 1
    }

    private fun look() {
        val now = player.currentPosition
        val reached = planned.filter { it.positionMs in (seenMs + 1)..now }
        seenMs = now
        // The first skips ahead, which may leave the others behind or cancel them.
        reached.minByOrNull { it.positionMs }?.onReached?.invoke()
    }

    private companion object {
        const val LOOK_MS = 500L
    }
}
