package io.github.digster.sonic.core.playback

import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Why an episode does not play, as far as the listener can do something about it. */
enum class PlaybackProblem {
    /** The server cannot be reached: no network, or a very slow one. */
    CONNECTION,

    /** The server has no audio at the address any more, or does not hand it out. */
    GONE,

    /** The audio is there, and cannot be played. */
    UNPLAYABLE,

    OTHER,
    ;

    companion object {
        fun of(error: PlaybackException): PlaybackProblem =
            when (error.errorCode) {
                PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
                PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT,
                -> CONNECTION

                PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
                PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND,
                PlaybackException.ERROR_CODE_IO_INVALID_HTTP_CONTENT_TYPE,
                PlaybackException.ERROR_CODE_IO_NO_PERMISSION,
                -> GONE

                // The 3000s are about the file's format, the 4000s about decoding it.
                in 3000..4999 -> UNPLAYABLE

                else -> OTHER
            }
    }
}

/** Plays; after a failure the player has to be made ready again first, from where it stopped. */
internal fun Player.playAgain() {
    if (playerError != null) prepare()
    play()
}

/**
 * Holds back a player's error until it has lasted a moment. One that is mended at
 * once, as [MissingFileRecovery] does, is not worth a word, and would only flash.
 */
internal class LastingProblem(
    private val scope: CoroutineScope,
    private val onChange: () -> Unit,
) {
    /** What is wrong; null while the player is well, or may still mend itself. */
    var problem: PlaybackProblem? = null
        private set
    private var waiting: Job? = null

    /** Call it whenever the player changes. */
    fun follow(player: Player) {
        if (player.playerError == null) {
            waiting?.cancel()
            waiting = null
            problem = null
            return
        }
        if (problem != null || waiting != null) return
        waiting =
            scope.launch {
                delay(MENDING_MS)
                waiting = null
                problem = player.playerError?.let(PlaybackProblem::of)
                if (problem != null) onChange()
            }
    }

    companion object {
        const val MENDING_MS = 700L
    }
}
