package io.github.digster.sonic.core.playback

import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.Label
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import androidx.media3.extractor.metadata.id3.ApicFrame
import androidx.media3.extractor.metadata.id3.ChapterFrame
import androidx.media3.extractor.metadata.id3.ChapterTocFrame
import androidx.media3.extractor.metadata.id3.Id3Frame
import androidx.media3.extractor.metadata.id3.TextInformationFrame
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import io.github.digster.sonic.core.model.Chapter
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import androidx.media3.extractor.metadata.Chapter as MediaChapter

/** Chapters read from the audio file, and skips of the lengths in Settings. */
@OptIn(UnstableApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class PlayerExtrasTest {
    private fun chap(
        id: String,
        startMs: Int,
        title: String?,
    ) = ChapterFrame(
        id,
        startMs,
        startMs + 1000,
        -1,
        -1,
        title?.let { arrayOf<Id3Frame>(TextInformationFrame("TIT2", null, listOf(it))) } ?: emptyArray(),
    )

    @Test
    fun `ID3 chapters become Sonic's chapters, in order, with their titles`() {
        val entries =
            listOf(
                chap("ch2", 60_000, "Interview"),
                // The contents list, not a chapter.
                ChapterTocFrame("toc", true, true, arrayOf("ch1", "ch2"), emptyArray()),
                chap("ch1", 0, "Intro"),
                ApicFrame("image/jpeg", "cover", 3, ByteArray(0)), // artwork, not a chapter
                chap("ch3", 120_000, null),
            )
        assertEquals(
            listOf(Chapter(0, "Intro"), Chapter(60_000, "Interview"), Chapter(120_000, null)),
            EmbeddedChapters.from(entries),
        )
    }

    @Test
    fun `hidden chapters, which only change artwork, are left out`() {
        val hidden =
            MediaChapter
                .Builder()
                .setStartTimeMs(30_000)
                .setHidden(true)
                .setTitle(Label(null, "Artwork"))
                .build()
        val shown =
            MediaChapter
                .Builder()
                .setStartTimeMs(0)
                .setTitle(Label(null, "Start"))
                .build()
        assertEquals(listOf(Chapter(0, "Start")), EmbeddedChapters.from(listOf(hidden, shown)))
    }

    /** A player that only records where it was asked to go. */
    private class StubPlayer(
        var positionMs: Long,
        private val durationMs: Long,
    ) : SimpleBasePlayer(Looper.getMainLooper()) {
        override fun getState(): State =
            State
                .Builder()
                .setAvailableCommands(
                    Player.Commands
                        .Builder()
                        .addAllCommands()
                        .build(),
                ).setPlaylist(
                    listOf(
                        MediaItemData
                            .Builder("episode")
                            .setMediaItem(MediaItem.fromUri("https://media.example.com/a.mp3"))
                            .setDurationUs(durationMs * 1000)
                            .build(),
                    ),
                ).setContentPositionMs(positionMs)
                .build()

        /** Moves the playhead as playback would, and tells the base player its state changed. */
        fun moveTo(ms: Long) {
            positionMs = ms
            invalidateState()
        }

        override fun handleSeek(
            mediaItemIndex: Int,
            positionMs: Long,
            seekCommand: Int,
        ): ListenableFuture<*> {
            this.positionMs = positionMs
            return Futures.immediateVoidFuture()
        }
    }

    @Test
    fun `skips jump the lengths in Settings, and change when the setting does`() {
        val stub = StubPlayer(positionMs = 100_000, durationMs = 600_000)
        var lengths = SkipLengths(backSec = 10, forwardSec = 45)
        val player = SkippingPlayer(stub) { lengths }
        assertEquals(10_000L, player.seekBackIncrement)
        player.seekBack()
        assertEquals(90_000L, stub.positionMs)
        player.seekForward()
        assertEquals(135_000L, stub.positionMs)

        lengths = SkipLengths(backSec = 60, forwardSec = 90)
        player.seekBack()
        assertEquals(75_000L, stub.positionMs)
        assertEquals(90_000L, player.seekForwardIncrement)
    }

    @Test
    fun `skips stop at the start and the end of the episode`() {
        val stub = StubPlayer(positionMs = 5_000, durationMs = 600_000)
        val player = SkippingPlayer(stub) { SkipLengths(backSec = 30, forwardSec = 30) }
        player.seekBack()
        assertEquals(0L, stub.positionMs)
        stub.moveTo(590_000)
        player.seekForward()
        assertEquals(600_000L, stub.positionMs)
    }
}
