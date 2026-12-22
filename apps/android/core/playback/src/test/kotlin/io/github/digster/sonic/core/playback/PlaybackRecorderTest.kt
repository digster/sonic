package io.github.digster.sonic.core.playback

import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PlaybackRecorderTest {
    private data class Progress(
        val ref: EpisodeRef,
        val positionSec: Long,
        val durationSec: Long?,
        val played: Boolean,
    )

    private data class Stretch(
        val ref: EpisodeRef,
        val startedAt: Long,
        val listenedSec: Long,
        val completed: Boolean,
    )

    private class FakeSink : ListeningSink {
        val progress = mutableListOf<Progress>()
        val stretches = mutableListOf<Stretch>()

        override suspend fun saveProgress(
            ref: EpisodeRef,
            positionSec: Long,
            durationSec: Long?,
            played: Boolean,
        ) {
            progress += Progress(ref, positionSec, durationSec, played)
        }

        override suspend fun recordListening(
            ref: EpisodeRef,
            startedAtMillis: Long,
            listenedSec: Long,
            completed: Boolean,
        ) {
            stretches += Stretch(ref, startedAtMillis, listenedSec, completed)
        }
    }

    private val a = EpisodeRef("917393e3-1b1e-5cef-ace4-edaa54e1f810", "a")
    private val b = EpisodeRef("917393e3-1b1e-5cef-ace4-edaa54e1f810", "b")
    private var now = 1_000_000L
    private val sink = FakeSink()
    private val recorder = PlaybackRecorder(sink, { now })

    @Test
    fun `a stretch of listening is saved as progress and history on pause`() =
        runTest {
            recorder.started(a)
            recorder.playingChanged(true, positionMs = 60_000, durationMs = 1_800_000)
            now += 15_000
            recorder.tick(positionMs = 75_000, durationMs = 1_800_000)
            now += 45_000
            recorder.playingChanged(false, positionMs = 120_500, durationMs = 1_800_000)
            assertEquals(listOf(75L, 120L), sink.progress.map { it.positionSec })
            assertEquals(listOf(Stretch(a, 1_000_000, 60, completed = false)), sink.stretches)
        }

    @Test
    fun `short stretches are not history, but their position is kept`() =
        runTest {
            recorder.started(a)
            recorder.playingChanged(true, 0, null)
            now += 4_000
            recorder.playingChanged(false, 4_000, null)
            assertEquals(emptyList<Stretch>(), sink.stretches)
            assertEquals(4L, sink.progress.single().positionSec)
        }

    @Test
    fun `playing to the end marks the episode played and the stretch completed`() =
        runTest {
            recorder.started(a)
            recorder.playingChanged(true, 1_700_000, 1_800_000)
            now += 100_000
            recorder.ended(1_800_000)
            recorder.ended(1_800_000) // the player reports the end twice: no second write
            recorder.leaving(0, 1_800_000) // nor is "played" undone when it is replaced
            assertEquals(listOf(Progress(a, 0, 1800, played = true)), sink.progress)
            assertEquals(listOf(Stretch(a, 1_000_000, 100, completed = true)), sink.stretches)
        }

    @Test
    fun `replacing an episode saves where it stood first`() =
        runTest {
            recorder.started(a)
            recorder.playingChanged(true, 0, 1_800_000)
            now += 30_000
            recorder.leaving(30_000, 1_800_000)
            recorder.started(b)
            assertEquals(Progress(a, 30, 1800, played = false), sink.progress.single())
            assertEquals(a, sink.stretches.single().ref)
            assertEquals(b, recorder.episode)
        }

    @Test
    fun `a seek made while paused is saved at once`() =
        runTest {
            recorder.started(a)
            recorder.playingChanged(true, 60_000, 1_800_000)
            now += 20_000
            recorder.playingChanged(false, 80_000, 1_800_000)
            // Paused, the listener jumps to the next chapter and leaves: no tick or pause will follow.
            recorder.seeked(positionMs = 300_000, durationMs = 1_800_000)
            assertEquals(Progress(a, 300, 1800, played = false), sink.progress.last())
        }

    @Test
    fun `a seek while playing is saved too, without ending the stretch`() =
        runTest {
            recorder.started(a)
            recorder.playingChanged(true, 0, 1_800_000)
            now += 20_000
            recorder.seeked(positionMs = 600_000, durationMs = 1_800_000)
            now += 20_000
            recorder.playingChanged(false, 620_000, 1_800_000)
            assertEquals(listOf(600L, 620L), sink.progress.map { it.positionSec })
            assertEquals(40L, sink.stretches.single().listenedSec)
        }

    @Test
    fun `a seek after the end leaves the episode played`() =
        runTest {
            recorder.started(a)
            recorder.playingChanged(true, 1_790_000, 1_800_000)
            recorder.ended(1_800_000)
            recorder.seeked(positionMs = 0, durationMs = 1_800_000)
            assertEquals(listOf(Progress(a, 0, 1800, played = true)), sink.progress)
        }

    @Test
    fun `nothing is written without a current episode, or while paused`() =
        runTest {
            recorder.tick(10_000, null)
            recorder.playingChanged(false, 10_000, null)
            recorder.started(a)
            recorder.tick(10_000, null) // not playing: a tick while paused writes nothing
            assertEquals(emptyList<Progress>(), sink.progress)
            assertNull(sink.stretches.firstOrNull())
        }

    @Test
    fun `leaving an episode that is not playing saves nothing, its place is saved or untouched`() =
        runTest {
            // Loaded and never played.
            recorder.started(a)
            recorder.leaving(600_000, 1_800_000)
            assertEquals(emptyList<Progress>(), sink.progress)

            // Paused a while ago: the pause saved it, and another device may have moved on since.
            recorder.started(a)
            recorder.playingChanged(true, 0, 1_800_000)
            now += 30_000
            recorder.playingChanged(false, 30_000, 1_800_000)
            now += 600_000
            recorder.leaving(30_000, 1_800_000)
            assertEquals(listOf(30L), sink.progress.map { it.positionSec })
        }

    @Test
    fun `media ids round-trip any episode key`() {
        val ref = EpisodeRef("917393e3-1b1e-5cef-ace4-edaa54e1f810", "https://x.example.com/a/b?c=1|2")
        assertEquals(ref, MediaIds.decode(MediaIds.encode(ref)))
        assertNull(MediaIds.decode("short/x"))
        assertNull(MediaIds.decode("917393e3-1b1e-5cef-ace4-edaa54e1f810"))
    }

    @Test
    fun `the sleep fade is full volume until the last seconds`() {
        assertEquals(1f, SleepTimer.volume(60_000))
        assertEquals(0.5f, SleepTimer.volume(5_000))
        assertEquals(0f, SleepTimer.volume(-1))
    }
}
