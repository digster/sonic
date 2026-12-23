package io.github.digster.sonic.core.playback

import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** What the screens are told of an episode that does not play, and how Play brings it back. */
@OptIn(UnstableApi::class)
@kotlin.OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class PlaybackProblemTest {
    /** A player with an episode, which fails as told and notes what it is asked. */
    private class FailingPlayer : SimpleBasePlayer(Looper.getMainLooper()) {
        val calls = mutableListOf<String>()
        private var error: PlaybackException? = null

        fun fail(code: Int?) {
            error = code?.let { PlaybackException("failed", null, it) }
            invalidateState()
        }

        override fun getState(): State =
            State
                .Builder()
                .setAvailableCommands(
                    Player.Commands
                        .Builder()
                        .addAllCommands()
                        .build(),
                ).setPlaylist(listOf(MediaItemData.Builder("a").setMediaItem(MediaItem.EMPTY).build()))
                .setPlaybackState(if (error != null) Player.STATE_IDLE else Player.STATE_READY)
                .setPlayerError(error)
                .build()

        override fun handlePrepare(): ListenableFuture<*> {
            calls += "prepare"
            error = null
            return Futures.immediateVoidFuture()
        }

        override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
            calls += "play=$playWhenReady"
            return Futures.immediateVoidFuture()
        }
    }

    private val player = FailingPlayer().apply { playbackState }

    @Test
    fun `an error is told once it has lasted, and gone once the player is well`() =
        runTest {
            var changes = 0
            val lasting = LastingProblem(backgroundScope) { changes++ }
            player.fail(PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED)
            lasting.follow(player)
            assertNull(lasting.problem)
            advanceTimeBy(LastingProblem.MENDING_MS)
            runCurrent()
            assertEquals(PlaybackProblem.CONNECTION to 1, lasting.problem to changes)
            player.fail(null)
            lasting.follow(player)
            assertNull(lasting.problem)
        }

    @Test
    fun `an error that is mended at once is never told`() =
        runTest {
            var changes = 0
            val lasting = LastingProblem(backgroundScope) { changes++ }
            player.fail(PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND)
            lasting.follow(player)
            advanceTimeBy(200)
            player.fail(null)
            lasting.follow(player)
            advanceTimeBy(5_000)
            assertEquals(null to 0, lasting.problem to changes)
        }

    @Test
    fun `playing after a failure makes the player ready again first`() {
        player.playAgain()
        player.fail(PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS)
        player.playAgain()
        assertEquals(listOf("play=true", "prepare", "play=true"), player.calls)
    }

    @Test
    fun `what can be done about it decides what is said`() {
        fun of(code: Int) = PlaybackProblem.of(PlaybackException("failed", null, code))
        assertEquals(PlaybackProblem.CONNECTION, of(PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT))
        assertEquals(PlaybackProblem.GONE, of(PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS))
        assertEquals(PlaybackProblem.UNPLAYABLE, of(PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED))
        assertEquals(PlaybackProblem.UNPLAYABLE, of(PlaybackException.ERROR_CODE_DECODING_FAILED))
        assertEquals(PlaybackProblem.OTHER, of(PlaybackException.ERROR_CODE_UNSPECIFIED))
    }
}
