package io.github.digster.sonic

import android.os.Bundle
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.DeviceInfo
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaSession
import io.github.digster.sonic.core.data.QueueRepository
import io.github.digster.sonic.core.data.db.DigestEntity
import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.ProgressEntity
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.playback.DigestInPlay
import io.github.digster.sonic.core.playback.FakeSpeaker
import io.github.digster.sonic.core.playback.PlaybackService
import io.github.digster.sonic.core.playback.SleepSetting
import io.github.digster.sonic.core.playback.SleepTimer
import io.github.digster.sonic.core.playback.SoundOutput
import io.github.digster.sonic.core.playback.SpeakerStatus
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ServiceController
import org.robolectric.annotation.Config
import java.time.Duration

/**
 * The real playback service over a real database, with a speaker that has no
 * network: an episode goes over to it and comes back, and what Sonic does with
 * an episode (its place, its end, its show's skips, the sleep timer) goes on there.
 */
@OptIn(UnstableApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = PlaybackTestApplication::class)
class PlaybackServiceSpeakerTest {
    private val app = RuntimeEnvironment.getApplication() as PlaybackTestApplication
    private val db get() = app.database
    private val show = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    private val speaker = FakeSpeaker()
    private lateinit var service: ServiceController<PlaybackService>
    private lateinit var session: MediaSession
    private val player: Player get() = session.player
    private var isClosed = false

    @Before
    fun setUp() {
        SleepTimer.set(SleepSetting.Off)
        runBlocking {
            db.podcasts().upsert(podcast())
            db.episodes().upsert(listOf(episode("a"), episode("b")))
            db.progress().upsert(ProgressEntity(show, "a", 600, 1_800, played = false, changedAt = 1_000))
        }
        service = Robolectric.buildService(PlaybackService::class.java).create()
        session = service.get().onGetSession(controller())!!
        settle()
    }

    @After
    fun tearDown() {
        close()
        SleepTimer.set(SleepSetting.Off)
        db.close()
    }

    private fun close() {
        if (isClosed) return
        isClosed = true
        service.destroy()
    }

    private fun controller() =
        MediaSession.ControllerInfo
            .createTestOnlyControllerInfo(app.packageName, 0, 0, 0, 0, true, Bundle.EMPTY, false)

    private fun settle() =
        repeat(20) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }

    /** Time goes by, for what looks at the speaker now and then. */
    private fun pass(millis: Long) =
        repeat((millis / 100).toInt()) {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(100))
            Thread.sleep(1)
        }

    private fun item(guid: String) =
        MediaItem
            .Builder()
            .setMediaId("$show/$guid")
            .setUri("file:///downloads/$guid.mp3")
            .build()

    private fun progress(guid: String) = runBlocking { db.progress().get(show, guid) }

    private val guid get() = player.currentMediaItem?.mediaId?.substringAfter('/')

    /** On the speaker, with the episode at 10:00. */
    private fun cast(plays: Boolean = true) {
        player.setMediaItem(item("a"), 600_000)
        player.prepare()
        player.playWhenReady = plays
        app.speakers.output.value = SoundOutput.On(speaker)
        settle()
        speaker.answer()
        settle()
    }

    @Test
    fun `a playing episode goes over to the speaker, from the publisher's address and its place`() {
        cast()
        assertEquals(listOf("load $show/a at 600000 playing 1.0"), speaker.asked)
        assertEquals("https://media.example.com/a.mp3", speaker.media?.url)
        assertEquals("audio/mp4", speaker.media?.type)
        assertEquals("Episode a" to "Copper Hour", speaker.media?.title to speaker.media?.show)
        assertTrue(player.isPlaying)
        assertEquals("a", guid)
        assertEquals(DeviceInfo.PLAYBACK_TYPE_REMOTE, player.deviceInfo.playbackType)
    }

    @Test
    fun `a paused one goes over paused, and nothing loaded stays nothing`() {
        app.speakers.output.value = SoundOutput.On(speaker)
        settle()
        assertEquals(0, player.mediaItemCount)
        app.speakers.output.value = SoundOutput.Phone()
        settle()
        cast(plays = false)
        assertEquals(listOf("load $show/a at 600000 paused 1.0"), speaker.asked)
        assertFalse(player.playWhenReady)
    }

    @Test
    fun `the screens see the episode all along`() {
        player.setMediaItem(item("a"), 600_000)
        player.prepare()
        player.play()
        settle()
        val seen = mutableListOf<String?>()
        app.speakers.output.value = SoundOutput.On(speaker)
        repeat(40) {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(5))
            Thread.sleep(2)
            seen += guid
        }
        assertEquals(setOf<String?>("a"), seen.toSet())
        assertEquals(Player.STATE_BUFFERING, player.playbackState)
    }

    @Test
    fun `chosen the phone, it plays on here, and with the speaker lost it waits here`() {
        cast()
        speaker.positionMs = 700_000
        app.speakers.disconnect(goesOn = true)
        settle()
        assertEquals(DeviceInfo.PLAYBACK_TYPE_LOCAL, player.deviceInfo.playbackType)
        assertEquals("a", guid)
        assertEquals(700_000, player.currentPosition)
        assertTrue(player.playWhenReady)
        assertEquals(700L, progress("a")?.positionSec)

        val second = FakeSpeaker("Bath")
        app.speakers.output.value = SoundOutput.On(second)
        settle()
        second.answer()
        second.positionMs = 800_000
        settle()
        app.speakers.output.value = SoundOutput.Phone(goesOn = false)
        settle()
        assertEquals(800_000, player.currentPosition)
        assertFalse(player.playWhenReady)
    }

    @Test
    fun `from one speaker to another`() {
        cast()
        speaker.positionMs = 700_000
        val second = FakeSpeaker("Bath")
        app.speakers.output.value = SoundOutput.On(second)
        settle()
        assertEquals(listOf("load $show/a at 700000 playing 1.0"), second.asked)
    }

    @Test
    fun `its place is saved while it plays, and by a jump`() {
        cast()
        speaker.positionMs = 640_000
        pass(16_000)
        assertEquals(640L, progress("a")?.positionSec)
        player.seekTo(90_000)
        settle()
        assertEquals(90L, progress("a")?.positionSec)
        assertEquals("seek 90000", speaker.asked.last())
    }

    @Test
    fun `at its end it is played, and Up Next goes on on the speaker`() {
        runBlocking { QueueRepository(db).playLast(EpisodeRef(show, "b")) }
        cast()
        speaker.asked.clear()
        speaker.say(SpeakerStatus.Phase.ENDED)
        settle()
        assertEquals(true, progress("a")?.played)
        assertEquals("b", guid)
        assertEquals("load $show/b at 0 playing 1.0", speaker.asked.first())
        speaker.answer()
        settle()
        assertTrue(player.isPlaying)
    }

    @Test
    fun `the show's outro ends it there too`() {
        runBlocking {
            db.podcasts().upsert(podcast().copy(skipOutroSec = 60))
            QueueRepository(db).playLast(EpisodeRef(show, "b"))
        }
        cast()
        speaker.positionMs = 1_739_000
        pass(1_000)
        assertEquals("a", guid)
        speaker.positionMs = 1_740_200
        pass(1_000)
        settle()
        assertEquals(true, progress("a")?.played)
        assertEquals("b", guid)
    }

    @Test
    fun `ads are skipped there once the speaker says how long its audio is, whatever the feed claims`() {
        runBlocking {
            val record =
                """{"podcastId": "$show", "episodeGuid": "a", "audioMs": 1800000, "chapters": [],
                    "ads": [{"startMs": 610000, "endMs": 640000}]}"""
            db.digests().upsert(DigestEntity(show, "a", changedAt = 1, hasTranscript = false, recordJson = record))
        }
        app.skipsAds.value = true
        cast()
        assertEquals(1_800_000, player.duration) // as long as the last play, or the feed, had it
        speaker.positionMs = 612_000
        pass(1_000)
        settle()
        assertTrue(
            DigestInPlay.state.value.ads
                .isEmpty(),
        )
        assertFalse(speaker.asked.any { it.startsWith("seek") })

        speaker.positionMs = 605_000
        speaker.durationMs = 1_800_200
        speaker.say(SpeakerStatus.Phase.PLAYING)
        pass(1_000)
        settle()
        assertEquals(1, DigestInPlay.state.value.ads.size)
        speaker.positionMs = 610_100
        pass(1_000)
        settle()
        assertEquals("seek 640000", speaker.asked.last())
    }

    @Test
    fun `sleeping at the end of the episode stops there`() {
        runBlocking { QueueRepository(db).playLast(EpisodeRef(show, "b")) }
        cast()
        SleepTimer.set(SleepSetting.EndOfEpisode)
        settle()
        speaker.say(SpeakerStatus.Phase.ENDED)
        settle()
        assertEquals("a", guid)
        assertEquals(true, progress("a")?.played)
        assertEquals(SleepSetting.Off, SleepTimer.setting.value)
    }

    @Test
    fun `the sleep timer pauses the speaker`() {
        cast()
        SleepTimer.set(SleepSetting.At(System.currentTimeMillis() - 1))
        settle()
        assertEquals("pause", speaker.asked.last())
        assertFalse(player.playWhenReady)
    }

    @Test
    fun `an episode chosen while casting plays on the speaker`() {
        cast()
        speaker.asked.clear()
        val callback =
            MediaSession::class.java
                .getDeclaredMethod("getImpl")
                .apply { isAccessible = true }
                .invoke(session)!!
                .let { impl ->
                    impl.javaClass
                        .getDeclaredField("callback")
                        .apply { isAccessible = true }
                        .get(impl) as MediaSession.Callback
                }
        val asked = mutableListOf(MediaItem.Builder().setMediaId("$show/b").build())
        val resolved = callback.onSetMediaItems(session, controller(), asked, 0, C.TIME_UNSET)
        settle()
        val chosen = resolved.get()
        player.setMediaItems(chosen.mediaItems, chosen.startIndex, chosen.startPositionMs)
        settle()
        assertEquals(listOf("load $show/b at 0 playing 1.0"), speaker.asked)
        assertEquals("https://media.example.com/b.mp3", speaker.media?.url)
    }

    @Test
    fun `closing the service saves the place and lets the speaker go`() {
        cast()
        speaker.positionMs = 650_000
        close()
        assertEquals(650L, progress("a")?.positionSec)
        assertEquals(listOf("disconnect false"), app.speakers.asked)
    }

    private fun episode(guid: String) =
        EpisodeEntity(
            podcastId = show,
            guid = guid,
            title = "Episode $guid",
            publishedAt = null,
            enclosureUrl = "https://media.example.com/$guid.mp3",
            enclosureType = "audio/mp4",
            enclosureLength = null,
            durationSec = 1_800,
            season = null,
            episode = null,
            episodeType = null,
            explicit = null,
            link = null,
            imageUrl = null,
            description = null,
            chaptersUrl = null,
            firstSeenAt = 0,
        )

    private fun podcast() =
        PodcastEntity(
            id = show,
            feedUrl = "https://feeds.example.com/show.xml",
            title = "Copper Hour",
            author = null,
            description = null,
            imageUrl = null,
            link = null,
            language = null,
            explicit = null,
            type = null,
            subscribedAt = 0,
            changedAt = 0,
        )
}
