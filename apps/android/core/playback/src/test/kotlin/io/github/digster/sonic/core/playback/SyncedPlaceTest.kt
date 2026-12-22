package io.github.digster.sonic.core.playback

import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** What the player does about a place another device left an episode at. */
@OptIn(UnstableApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class SyncedPlaceTest {
    private val episode = "917393e3-1b1e-5cef-ace4-edaa54e1f810/a"
    private val another = "917393e3-1b1e-5cef-ace4-edaa54e1f810/b"

    /** A player holding one episode, that remembers where it was sent and whether it was paused. */
    private class HeldPlayer(
        var mediaId: String?,
        var positionMs: Long = 600_000,
        var wantsToPlay: Boolean = false,
        var state: Int = Player.STATE_READY,
    ) : SimpleBasePlayer(Looper.getMainLooper()) {
        val asked = mutableListOf<String>()

        override fun getState(): State {
            val items =
                mediaId?.let {
                    listOf(MediaItemData.Builder(it).setMediaItem(MediaItem.Builder().setMediaId(it).build()).build())
                }
            return State
                .Builder()
                .setAvailableCommands(
                    Player.Commands
                        .Builder()
                        .addAllCommands()
                        .build(),
                ).setPlaylist(items.orEmpty())
                .setContentPositionMs(positionMs)
                .setPlayWhenReady(wantsToPlay, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
                .setPlaybackState(if (items == null) Player.STATE_IDLE else state)
                .build()
        }

        override fun handleSeek(
            mediaItemIndex: Int,
            positionMs: Long,
            seekCommand: Int,
        ): ListenableFuture<*> {
            asked += "seek $positionMs"
            this.positionMs = positionMs
            if (state == Player.STATE_ENDED) state = Player.STATE_READY
            return Futures.immediateVoidFuture()
        }

        override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
            asked += if (playWhenReady) "play" else "pause"
            wantsToPlay = playWhenReady
            return Futures.immediateVoidFuture()
        }

        fun change(change: HeldPlayer.() -> Unit) {
            change()
            invalidateState()
        }
    }

    @Test
    fun `a paused episode moves to the synced place, and the jump is known as no listener's`() =
        runTest {
            val player = HeldPlayer(episode)
            val place = SyncedPlace(player) { SyncedPlace.Place(1800) }
            val own = mutableListOf<Boolean>()
            player.addListener(
                object : Player.Listener {
                    override fun onPositionDiscontinuity(
                        oldPosition: Player.PositionInfo,
                        newPosition: Player.PositionInfo,
                        reason: Int,
                    ) {
                        own += place.isOwnJump(newPosition.positionMs)
                    }
                },
            )

            place.follow()
            assertEquals(listOf("seek 1800000"), player.asked)

            // The listener's own jump, even to the same place, is theirs.
            player.seekTo(60_000)
            player.seekTo(1_800_000)
            assertEquals(listOf(true, false, false), own)
        }

    @Test
    fun `an episode finished elsewhere goes back to its start, without playing`() =
        runTest {
            val player = HeldPlayer(episode)
            SyncedPlace(player) { SyncedPlace.Place(0) }.follow()
            assertEquals(listOf("seek 0"), player.asked)
            assertFalse(player.playWhenReady)
        }

    @Test
    fun `an episode that ended here and went on elsewhere is paused before it moves, so no sound starts`() =
        runTest {
            val player = HeldPlayer(episode, 1_800_000, wantsToPlay = true, state = Player.STATE_ENDED)
            SyncedPlace(player) { SyncedPlace.Place(0) }.follow() // ended here too: it starts over anyway
            assertEquals(emptyList<String>(), player.asked)

            SyncedPlace(player) { SyncedPlace.Place(700) }.follow()
            assertEquals(listOf("pause", "seek 700000"), player.asked)
        }

    @Test
    fun `an episode playing, one in its place already, an unknown one and an empty player are left alone`() =
        runTest {
            for (state in listOf(Player.STATE_READY, Player.STATE_BUFFERING)) {
                val playing = HeldPlayer(episode, wantsToPlay = true, state = state)
                SyncedPlace(playing) { SyncedPlace.Place(1800) }.follow()
                assertEquals(emptyList<String>(), playing.asked)
            }
            val there = HeldPlayer(episode, positionMs = 600_900)
            SyncedPlace(there) { SyncedPlace.Place(600) }.follow() // the library keeps whole seconds
            SyncedPlace(there) { null }.follow()
            assertEquals(emptyList<String>(), there.asked)

            val empty = HeldPlayer(null)
            SyncedPlace(empty) { SyncedPlace.Place(1800) }.follow()
            assertEquals(emptyList<String>(), empty.asked)
        }

    @Test
    fun `Play pressed, or another episode chosen, while the place is looked up wins`() =
        runTest {
            val player = HeldPlayer(episode)
            SyncedPlace(player) {
                player.change { wantsToPlay = true }
                SyncedPlace.Place(1800)
            }.follow()
            assertEquals(emptyList<String>(), player.asked)

            val changed = HeldPlayer(episode)
            SyncedPlace(changed) {
                changed.change { mediaId = another }
                SyncedPlace.Place(1800)
            }.follow()
            assertEquals(emptyList<String>(), changed.asked)
        }

    @Test
    fun `a place within the show's intro is as good as the intro's end`() =
        runTest {
            // Another device never started it: here it waits, or was moved back to hear the intro.
            for (here in listOf(0L, 10_000L, 30_000L)) {
                val player = HeldPlayer(episode, positionMs = here)
                SyncedPlace(player) { SyncedPlace.Place(startSec = 30, introEndSec = 30) }.follow()
                assertEquals(emptyList<String>(), player.asked)
            }
            val further = HeldPlayer(episode, positionMs = 90_000)
            SyncedPlace(further) { SyncedPlace.Place(startSec = 30, introEndSec = 30) }.follow()
            assertEquals(listOf("seek 30000"), further.asked)
        }
}
