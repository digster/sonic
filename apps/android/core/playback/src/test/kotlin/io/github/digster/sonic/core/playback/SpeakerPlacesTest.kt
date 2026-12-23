package io.github.digster.sonic.core.playback

import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.util.UnstableApi
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** Places in an episode that a speaker plays: found by looking where it is. */
@OptIn(UnstableApi::class)
@kotlin.OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class SpeakerPlacesTest {
    private val speaker = FakeSpeaker()
    private val player = SpeakerPlayer(speaker)
    private val reached = mutableListOf<Long>()

    private fun TestScope.watch(vararg places: Long): SpeakerPlaces {
        val watch = SpeakerPlaces(player, backgroundScope)
        player.addListener(watch)
        places.forEach { place -> watch.on(place) { reached += place } }
        player.setMediaItem(
            MediaItem
                .Builder()
                .setMediaId("a")
                .setUri("https://media.example.com/a.mp3")
                .build(),
            0,
        )
        player.prepare()
        player.play()
        speaker.answer()
        settle()
        return watch
    }

    private fun settle() = shadowOf(player.applicationLooper).idle()

    /** The speaker plays on to [positionMs]. */
    private fun TestScope.playsTo(positionMs: Long) {
        speaker.positionMs = positionMs
        settle()
        advanceTimeBy(600)
    }

    @Test
    fun `a place is reached by playing, once, and again after jumping back`() =
        runTest {
            watch(10_000)
            playsTo(9_800)
            assertEquals(emptyList<Long>(), reached)
            playsTo(10_300)
            playsTo(10_800)
            assertEquals(listOf(10_000L), reached)
            player.seekTo(9_000)
            settle()
            playsTo(10_100)
            assertEquals(listOf(10_000L, 10_000L), reached)
        }

    @Test
    fun `jumping over a place does not reach it, jumping onto it does`() =
        runTest {
            watch(10_000)
            playsTo(5_000)
            player.seekTo(20_000)
            settle()
            playsTo(20_500)
            assertEquals(emptyList<Long>(), reached)
            player.seekTo(10_000)
            settle()
            playsTo(10_400)
            assertEquals(listOf(10_000L), reached)
        }

    @Test
    fun `a place at the very start counts, one that was given up does not`() =
        runTest {
            val watch = watch(0)
            val given = watch.on(3_000) { reached += 3_000 }
            given.cancel()
            playsTo(4_000)
            assertEquals(listOf(0L), reached)
        }

    @Test
    fun `nothing is reached while it is paused`() =
        runTest {
            watch(10_000)
            playsTo(9_000)
            speaker.say(SpeakerStatus.Phase.PAUSED)
            settle()
            playsTo(10_500)
            assertEquals(emptyList<Long>(), reached)
        }
}
