package io.github.digster.sonic.core.playback

import androidx.annotation.OptIn
import androidx.core.net.toUri
import androidx.media3.common.DeviceInfo
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** A speaker as a Media3 player: what is asked of it, and what its word means. */
@OptIn(UnstableApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class SpeakerPlayerTest {
    private val speaker = FakeSpeaker()
    private val player = SpeakerPlayer(speaker)

    private fun episode(id: String) =
        MediaItem
            .Builder()
            .setMediaId(id)
            .setUri("https://media.example.com/$id.mp3")
            .setMediaMetadata(
                MediaMetadata
                    .Builder()
                    .setTitle("Episode $id")
                    .setArtist("Copper Hour")
                    .setArtworkUri("https://media.example.com/$id.jpg".toUri())
                    .setDurationMs(1_800_000)
                    .build(),
            ).build()

    /** An episode that plays on the speaker from [at]. */
    private fun play(
        id: String = "a",
        at: Long = 60_000,
    ) {
        player.setMediaItem(episode(id), at)
        player.prepare()
        player.play()
        speaker.answer()
        settle()
    }

    private fun settle() = shadowOf(player.applicationLooper).idle()

    @Test
    fun `an episode is handed over with its place, and is there before the speaker has it`() {
        player.setPlaybackSpeed(1.5f)
        player.setMediaItem(episode("a"), 60_000)
        player.playWhenReady = true
        player.prepare()
        settle()
        assertEquals("a", player.currentMediaItem?.mediaId)
        assertEquals(Player.STATE_BUFFERING, player.playbackState)
        assertEquals(60_000, player.currentPosition)
        assertEquals(1_800_000, player.duration)
        assertEquals(listOf("load a at 60000 playing 1.5"), speaker.asked)
        val media = speaker.media!!
        assertEquals("https://media.example.com/a.mp3", media.url)
        assertEquals("audio/mpeg", media.type) // the feed did not say
        assertEquals("Episode a" to "Copper Hour", media.title to media.show)
        assertEquals("https://media.example.com/a.jpg", media.artworkUrl)

        speaker.answer()
        settle()
        assertTrue(player.isPlaying)
        speaker.positionMs = 75_000
        assertEquals(75_000, player.currentPosition)
        assertEquals(DeviceInfo.PLAYBACK_TYPE_REMOTE, player.deviceInfo.playbackType)
    }

    @Test
    fun `what is asked while the speaker loads is passed on when it has`() {
        player.setMediaItem(episode("a"), 60_000)
        player.prepare()
        player.play()
        player.seekTo(90_000)
        player.setPlaybackSpeed(2f)
        settle()
        assertEquals(listOf("load a at 60000 paused 1.0"), speaker.asked)
        assertEquals(90_000, player.currentPosition)
        speaker.answer()
        settle()
        assertEquals(listOf("seek 90000", "speed 2.0", "play"), speaker.asked.drop(1))
        assertTrue(player.playWhenReady)
    }

    @Test
    fun `an answer about the episode before is not taken for the new one's`() {
        player.setMediaItem(episode("a"), 0)
        player.prepare()
        val late = speaker.unanswered.single()
        player.setMediaItem(episode("b"), 0)
        settle()
        late.set(Unit)
        settle()
        assertEquals(Player.STATE_BUFFERING, player.playbackState)
        speaker.answer()
        settle()
        assertEquals(Player.STATE_READY, player.playbackState)
        assertEquals("b", speaker.media?.mediaId)
    }

    @Test
    fun `the end of an episode is an end, and a jump back from it loads it again`() {
        play()
        speaker.say(SpeakerStatus.Phase.ENDED, positionMs = 0)
        settle()
        assertEquals(Player.STATE_ENDED, player.playbackState)
        assertFalse(player.isPlaying)
        assertEquals(1_800_000, player.currentPosition)

        speaker.asked.clear()
        player.seekTo(5_000)
        settle()
        assertEquals(listOf("load a at 5000 playing 1.0"), speaker.asked)
    }

    @Test
    fun `after its end a paused episode only moves, and loads when it is played`() {
        play()
        speaker.say(SpeakerStatus.Phase.ENDED)
        settle()
        speaker.asked.clear()
        player.pause()
        player.seekTo(2_000)
        settle()
        assertEquals(emptyList<String>(), speaker.asked)
        assertEquals(2_000, player.currentPosition)
        player.play()
        settle()
        assertEquals(listOf("load a at 2000 playing 1.0"), speaker.asked)
    }

    @Test
    fun `the speaker's word counts when it is paused or stopped from elsewhere`() {
        play()
        speaker.say(SpeakerStatus.Phase.PAUSED, positionMs = 80_000)
        settle()
        assertFalse(player.playWhenReady)
        assertEquals(Player.STATE_READY, player.playbackState)
        speaker.say(SpeakerStatus.Phase.PLAYING, positionMs = 80_000)
        settle()
        assertTrue(player.isPlaying)

        // "Hey Google, stop": the speaker forgets the episode, Sonic does not.
        speaker.say(SpeakerStatus.Phase.IDLE)
        settle()
        assertFalse(player.playWhenReady)
        assertEquals("a", player.currentMediaItem?.mediaId)
        assertEquals(80_000, player.currentPosition)
        speaker.asked.clear()
        player.play()
        settle()
        assertEquals(listOf("load a at 80000 playing 1.0"), speaker.asked)
    }

    @Test
    fun `an episode the speaker cannot play is an error, and can be tried again`() {
        player.setMediaItem(episode("a"), 60_000)
        player.prepare()
        player.play()
        speaker.answer(SpeakerStatus.Phase.FAILED)
        settle()
        assertNotNull(player.playerError)
        assertEquals(Player.STATE_IDLE, player.playbackState)
        assertEquals(60_000, player.currentPosition)

        speaker.asked.clear()
        player.playAgain()
        speaker.answer()
        settle()
        assertNull(player.playerError)
        assertEquals(listOf("load a at 60000 playing 1.0"), speaker.asked)
        assertTrue(player.isPlaying)
    }

    /** A real one did this after jumps to the very end and back; loaded again it played on. */
    @Test
    fun `a speaker that gives up in the middle is given the episode once more, from there`() {
        play()
        speaker.asked.clear()
        speaker.say(SpeakerStatus.Phase.PLAYING, positionMs = 90_000)
        speaker.say(SpeakerStatus.Phase.FAILED)
        settle()
        assertEquals(listOf("load a at 90000 playing 1.0"), speaker.asked)
        assertNull(player.playerError)
        assertEquals(Player.STATE_BUFFERING, player.playbackState)
        speaker.answer()
        settle()
        assertTrue(player.isPlaying)

        // At the same place again: then it is the episode, and the listener is told, once.
        val errors = mutableListOf<PlaybackException>()
        player.addListener(
            object : Player.Listener {
                override fun onPlayerError(error: PlaybackException) {
                    errors += error
                }
            },
        )
        speaker.say(SpeakerStatus.Phase.PLAYING, positionMs = 92_000)
        speaker.say(SpeakerStatus.Phase.FAILED)
        settle()
        assertNotNull(player.playerError)
        player.pause()
        settle()
        assertEquals(1, errors.size)
        assertEquals(1, speaker.asked.size)
    }

    /** A speaker speaks up when something changes, and playing on is no change. */
    @Test
    fun `after a long stretch without a word it stops, or gives up, where it is`() {
        play()
        speaker.positionMs = 1_260_000
        speaker.say(SpeakerStatus.Phase.IDLE)
        settle()
        assertEquals(1_260_000, player.currentPosition)

        player.play()
        speaker.answer()
        settle()
        speaker.asked.clear()
        speaker.positionMs = 1_500_000
        speaker.say(SpeakerStatus.Phase.FAILED)
        settle()
        assertEquals(listOf("load a at 1500000 playing 1.0"), speaker.asked)
    }

    @Test
    fun `further on it may give up again`() {
        play()
        speaker.say(SpeakerStatus.Phase.PLAYING, positionMs = 90_000)
        speaker.say(SpeakerStatus.Phase.FAILED)
        speaker.answer()
        settle()
        speaker.asked.clear()
        speaker.say(SpeakerStatus.Phase.PLAYING, positionMs = 200_000)
        speaker.say(SpeakerStatus.Phase.FAILED)
        settle()
        assertEquals(listOf("load a at 200000 playing 1.0"), speaker.asked)
    }

    @Test
    fun `a speaker plays at twice the speed at most`() {
        play()
        player.setPlaybackSpeed(3f)
        settle()
        assertEquals("speed 2.0", speaker.asked.last())
        assertEquals(2f, player.playbackParameters.speed)
    }

    @Test
    fun `the next episode goes straight on when one was playing`() {
        play()
        speaker.asked.clear()
        player.setMediaItem(episode("b"), 10_000)
        settle()
        assertEquals(listOf("load b at 10000 playing 1.0"), speaker.asked)
        assertEquals("b", player.currentMediaItem?.mediaId)
        assertEquals(10_000, player.currentPosition)
    }

    @Test
    fun `the volume is the speaker's, from here and from there`() {
        play()
        player.setDeviceVolume(12, 0)
        assertEquals(12, speaker.volume)
        player.increaseDeviceVolume(0)
        assertEquals(13, speaker.volume)
        speaker.volume = 4
        speaker.onChange()
        settle()
        assertEquals(4, player.deviceVolume)
        player.setDeviceVolume(20, 0)
        player.increaseDeviceVolume(0)
        assertEquals(20, speaker.volume)
        player.setDeviceMuted(true, 0)
        assertTrue(speaker.isMuted)
    }
}
