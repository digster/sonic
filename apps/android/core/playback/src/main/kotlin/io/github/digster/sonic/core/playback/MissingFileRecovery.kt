package io.github.digster.sonic.core.playback

import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import timber.log.Timber

/**
 * Streams an episode whose downloaded file has gone. The player keeps the item
 * it was given, so an episode played from its download and then removed (on
 * playing it to the end, or by hand) fails with "file not found" the next time
 * Play is pressed. This asks the library again, which now gives the address
 * to stream from, and carries on from the same position, playing if it was
 * asked to (found on the phone's first run).
 *
 * Only a missing local file is retried, and only when the library gives
 * something else: a stream that fails, or an episode that still resolves to
 * the same file, is left to the error it has.
 */
internal class MissingFileRecovery(
    private val player: Player,
    private val scope: CoroutineScope,
    /** The episode's item as the library gives it now; null when it can no longer play. */
    private val resolve: suspend (mediaId: String) -> MediaItem?,
) : Player.Listener {
    private val log get() = Timber.tag("sonic.player")

    override fun onPlayerError(error: PlaybackException) {
        if (error.errorCode != PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND) return
        val item = player.currentMediaItem ?: return
        val missing = item.localConfiguration?.uri ?: return
        if (missing.scheme != "file") return
        val position = player.currentPosition
        val playWhenReady = player.playWhenReady
        scope.launch {
            val fresh = resolve(item.mediaId)
            val uri = fresh?.localConfiguration?.uri
            if (fresh == null || uri == missing) {
                log.w("the downloaded file of %s is gone and there is nothing else to play", item.mediaId)
                return@launch
            }
            log.i("the downloaded file of %s is gone; streaming it instead", item.mediaId)
            player.setMediaItem(fresh, position)
            player.prepare()
            player.playWhenReady = playWhenReady
        }
    }
}
