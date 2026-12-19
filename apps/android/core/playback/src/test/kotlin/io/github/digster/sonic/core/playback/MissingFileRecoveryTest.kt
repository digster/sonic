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
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/**
 * The phone's first run: an episode played to its end has its download
 * removed, and pressing Play again found the player still holding the deleted
 * file ("file not found", nothing on screen). It should stream instead.
 */
@OptIn(UnstableApi::class)
@kotlin.OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class MissingFileRecoveryTest {
    private val mediaId = "917393e3-1b1e-5cef-ace4-edaa54e1f810/a"
    private val downloaded =
        MediaItem
            .Builder()
            .setMediaId(mediaId)
            .setUri("file:///data/Podcasts/a.mp3")
            .build()
    private val streamed =
        MediaItem
            .Builder()
            .setMediaId(mediaId)
            .setUri("https://media.example.com/a.mp3")
            .build()

    /** A player that holds one item, fails as told, and records what it is asked to do. */
    private class FailingPlayer(
        var item: MediaItem,
    ) : SimpleBasePlayer(Looper.getMainLooper()) {
        var error: PlaybackException? = null
        var positionMs = 0L
        var wantsToPlay = true
        val set = mutableListOf<Pair<MediaItem, Long>>()
        var prepared = 0

        override fun getState(): State =
            State
                .Builder()
                .setAvailableCommands(
                    Player.Commands
                        .Builder()
                        .addAllCommands()
                        .build(),
                ).setPlaylist(listOf(MediaItemData.Builder(item.mediaId).setMediaItem(item).build()))
                .setContentPositionMs(positionMs)
                .setPlayWhenReady(wantsToPlay, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
                .setPlaybackState(if (error != null) Player.STATE_IDLE else Player.STATE_READY)
                .setPlayerError(error)
                .build()

        fun fail(code: Int) {
            error = PlaybackException("failed", null, code)
            invalidateState()
        }

        override fun handleSetMediaItems(
            mediaItems: MutableList<MediaItem>,
            startIndex: Int,
            startPositionMs: Long,
        ): ListenableFuture<*> {
            item = mediaItems.single()
            positionMs = startPositionMs
            set += item to startPositionMs
            return Futures.immediateVoidFuture()
        }

        override fun handlePrepare(): ListenableFuture<*> {
            prepared++
            error = null
            return Futures.immediateVoidFuture()
        }

        override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
            wantsToPlay = playWhenReady
            return Futures.immediateVoidFuture()
        }
    }

    private fun recover(
        player: FailingPlayer,
        resolved: MediaItem?,
    ): MutableList<String> {
        val asked = mutableListOf<String>()
        val scope = CoroutineScope(UnconfinedTestDispatcher())
        player.addListener(
            MissingFileRecovery(player, scope) {
                asked += it
                resolved
            },
        )
        // SimpleBasePlayer reads its first state lazily: read it now, so a failure is a change.
        check(player.playbackState == Player.STATE_READY)
        return asked
    }

    private fun idle() = shadowOf(Looper.getMainLooper()).idle()

    @Test
    fun `a downloaded file that is gone is replaced by the stream, where it stood`() {
        val player = FailingPlayer(downloaded).apply { positionMs = 125_000 }
        val asked = recover(player, streamed)

        player.fail(PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND)
        idle()

        assertEquals(listOf(mediaId), asked)
        assertEquals(listOf(streamed to 125_000L), player.set)
        assertEquals(1, player.prepared)
        assertTrue(player.playWhenReady)
    }

    @Test
    fun `other failures, and streams that fail, are left alone`() {
        val streaming = FailingPlayer(streamed)
        val askedStreaming = recover(streaming, streamed)
        streaming.fail(PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND)

        val network = FailingPlayer(downloaded)
        val askedNetwork = recover(network, streamed)
        network.fail(PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED)
        idle()

        assertTrue(askedStreaming.isEmpty() && askedNetwork.isEmpty())
        assertTrue(streaming.set.isEmpty() && network.set.isEmpty())
    }

    @Test
    fun `an episode that still resolves to the missing file is not retried`() {
        val player = FailingPlayer(downloaded)
        recover(player, downloaded)

        player.fail(PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND)
        idle()

        assertTrue(player.set.isEmpty())
        assertEquals(PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND, player.playerError?.errorCode)
    }

    @Test
    fun `an episode that no longer resolves stays as it is`() {
        val player = FailingPlayer(downloaded)
        recover(player, null)

        player.fail(PlaybackException.ERROR_CODE_IO_FILE_NOT_FOUND)
        idle()

        assertTrue(player.set.isEmpty())
        assertNull(player.set.firstOrNull())
    }
}
