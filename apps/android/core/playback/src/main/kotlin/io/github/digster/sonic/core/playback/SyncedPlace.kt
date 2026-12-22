package io.github.digster.sonic.core.playback

import androidx.media3.common.Player
import timber.log.Timber

/**
 * Moves a paused episode to where the library says it is, after a sync brought
 * the place another device left it at (0 when it was finished there). Without
 * this, pressing Play would go on from this phone's older place, and the next
 * save would put that over the newer one everywhere. The Mac's
 * `Player.catchUpWithLibrary`.
 *
 * An episode playing here is left alone: its own next save is the newest.
 * Called on the player's thread.
 */
internal class SyncedPlace(
    private val player: Player,
    /**
     * Where the library says an episode is, in seconds, once the player's own
     * saves are in it; null when the library does not know the episode.
     */
    private val placeOf: suspend (mediaId: String) -> Long?,
) {
    private val log get() = Timber.tag("sonic.player")

    /** Where [follow] just asked the player to go, until the player reports the jump. */
    private var movingTo: Long? = null

    suspend fun follow() {
        val mediaId = player.currentMediaItem?.mediaId ?: return
        if (isInUse()) return
        val placeSec = placeOf(mediaId) ?: return
        // Looking it up took a moment: Play may have been pressed, or another episode chosen.
        if (isInUse() || player.currentMediaItem?.mediaId != mediaId) return
        // At its end here, the episode already starts over from 0.
        val hereSec = if (player.playbackState == Player.STATE_ENDED) 0 else player.currentPosition / 1000
        if (placeSec == hereSec) return
        // An episode that ended still "wants to play": a seek alone would start it, unasked.
        if (player.playWhenReady) player.pause()
        log.i("moved %s from %d s to %d s (synced)", mediaId, hereSec, placeSec)
        movingTo = placeSec * 1000
        player.seekTo(placeSec * 1000)
    }

    /**
     * Whether the jump the player reports is [follow]'s own. It is no change of
     * the listener's, so it must not be saved as one: that would stamp the
     * other device's place as this phone's, now.
     */
    fun isOwnJump(positionMs: Long): Boolean {
        val own = movingTo
        movingTo = null
        return own == positionMs
    }

    /** Playing, or about to once it has data. */
    private fun isInUse(): Boolean =
        player.playWhenReady &&
            (player.playbackState == Player.STATE_READY || player.playbackState == Player.STATE_BUFFERING)
}
