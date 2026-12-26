package io.github.digster.sonic

import android.os.Bundle
import android.os.Looper
import android.os.SystemClock
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaSession
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.QueueRepository
import io.github.digster.sonic.core.data.db.ChapterSetEntity
import io.github.digster.sonic.core.data.db.ChapterSource
import io.github.digster.sonic.core.data.db.DigestEntity
import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.ProgressEntity
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.playback.DigestInPlay
import io.github.digster.sonic.core.playback.PlaybackService
import io.github.digster.sonic.core.playback.SleepSetting
import io.github.digster.sonic.core.playback.SleepTimer
import io.github.digster.sonic.core.playback.SoundSettings
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ServiceController
import org.robolectric.annotation.Config
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.time.Duration

/**
 * A show's own speed and skips in the real playback service and player, playing
 * real files (silence, a few seconds long) from a real database. The arithmetic
 * of the skips is fixtures/show-skips' (`EpisodeTrimTest`).
 */
@OptIn(UnstableApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = PlaybackTestApplication::class, shadows = [SteadyAudioTrack::class])
class PlaybackServiceShowTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val app = RuntimeEnvironment.getApplication() as PlaybackTestApplication
    private val db get() = app.database
    private val quick = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    private val plain = "9b024349-ccf0-5f69-a609-6b82873eab3c"
    private lateinit var service: ServiceController<PlaybackService>
    private lateinit var session: MediaSession
    private lateinit var player: Player

    /** Where ExoPlayer does its work. */
    private lateinit var playerThread: Looper

    @Before
    fun setUp() {
        SleepTimer.set(SleepSetting.Off)
        runBlocking {
            db.podcasts().upsert(podcast(quick).copy(playbackSpeed = 1.5, skipIntroSec = 2, skipOutroSec = 3))
            db.podcasts().upsert(podcast(plain))
            db.episodes().upsert(listOf(episode(quick, "a"), episode(quick, "b"), episode(plain, "c")))
        }
        service = Robolectric.buildService(PlaybackService::class.java).create()
        session = service.get().onGetSession(controller())!!
        player = session.player
        playerThread = ((player as ForwardingPlayer).wrappedPlayer as ExoPlayer).playbackLooper
    }

    @After
    fun tearDown() {
        service.destroy()
        SleepTimer.set(SleepSetting.Off)
        db.close()
    }

    private fun controller() =
        MediaSession.ControllerInfo
            .createTestOnlyControllerInfo(app.packageName, 0, 0, 0, 0, true, Bundle.EMPTY, false)

    /** The service's own callback; Media3 has no way to ask a session for it. */
    private fun callback(): MediaSession.Callback {
        val impl =
            MediaSession::class.java
                .getDeclaredMethod("getImpl")
                .apply { isAccessible = true }
                .invoke(session)!!
        val field = impl.javaClass.getDeclaredField("callback").apply { isAccessible = true }
        return field.get(impl) as MediaSession.Callback
    }

    /**
     * Runs the service's work until [condition] holds. The time limit is only there to end a test
     * that waits for what never comes, so it leaves a slow machine room.
     */
    private fun until(
        what: String,
        condition: () -> Boolean,
    ) {
        val deadline = System.nanoTime() + Duration.ofSeconds(30).toNanos()
        while (!condition()) {
            check(System.nanoTime() < deadline) {
                "waited for: $what; at ${player.currentPosition} of ${player.duration}, state ${player.playbackState}"
            }
            turn()
        }
    }

    /**
     * Moves Robolectric's clock on a little, which stands still by itself, and waits until the
     * player's thread has done what is due by then. Without the wait a busy machine lets the clock run
     * ahead of the player, which then finds itself behind the end of what it was to skip.
     */
    private fun turn() {
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(10))
        shadowOf(playerThread).idle()
        Thread.sleep(1) // for the threads that read the file and the database
    }

    /** Loads an episode as the app does: the service looks up the audio, the place and the show's settings. */
    private fun load(
        show: String,
        guid: String,
        startAtMs: Long? = null,
    ) {
        val item = MediaItem.Builder().setMediaId("$show/$guid").build()
        val start = startAtMs ?: C.TIME_UNSET
        val resolved = callback().onSetMediaItems(session, controller(), mutableListOf(item), 0, start)
        until("the episode to be looked up") { resolved.isDone }
        val items = resolved.get()
        player.setMediaItems(items.mediaItems, items.startIndex, items.startPositionMs)
        player.prepare()
        until("the audio to be read") { player.playbackState == Player.STATE_READY }
    }

    private fun played(
        show: String,
        guid: String,
    ) = runBlocking { db.progress().get(show, guid)?.played }

    private val guid get() = player.currentMediaItem?.mediaId?.substringAfter('/')

    @Test
    fun `an episode starts after its show's intro at its show's speed, and the next show's at the general one`() {
        load(quick, "a")
        assertEquals(2_000, player.currentPosition)
        assertEquals(1.5f, player.playbackParameters.speed)

        load(plain, "c")
        assertEquals(0, player.currentPosition)
        assertEquals(1f, player.playbackParameters.speed)
    }

    @Test
    fun `the speed chosen last is there from the first episode on, and a change to it leaves a show's own alone`() {
        app.speed.value = 1.8
        load(plain, "c")
        assertEquals(1.8f, player.playbackParameters.speed)
        app.speed.value = 1.2
        until("the new general speed") { player.playbackParameters.speed == 1.2f }

        load(quick, "a")
        assertEquals(1.5f, player.playbackParameters.speed)
        app.speed.value = 2.0
        repeat(20) { turn() }
        assertEquals(1.5f, player.playbackParameters.speed)
    }

    @Test
    fun `a place that was asked for is kept, inside the intro too`() {
        load(quick, "a", startAtMs = 500)
        assertEquals(500, player.currentPosition)
    }

    @Test
    fun `reaching the outro finishes the episode and goes on to Up Next`() {
        runBlocking { QueueRepository(db).playLast(EpisodeRef(quick, "b")) }
        load(quick, "a")
        player.seekTo(6_500)
        player.play()
        until("the next episode") { guid == "b" }
        until("the played mark") { played(quick, "a") == true }
        assertTrue(player.playWhenReady)
        assertTrue(player.currentPosition >= 2_000) // its own intro is skipped too
        assertEquals(0L, runBlocking { db.progress().get(quick, "a") }?.positionSec)
    }

    @Test
    fun `with nothing up next the outro stops the sound, back at the start, and the episode stays played`() {
        load(quick, "a")
        player.seekTo(6_500)
        player.play()
        until("the end at the outro") { !player.playWhenReady && player.currentPosition == 2_000L }
        until("the played mark") { played(quick, "a") == true }
        repeat(20) { turn() }
        assertEquals("a", guid)
        assertEquals(true, played(quick, "a"))
    }

    @Test
    fun `sleeping at the episode's end stops at the outro`() {
        runBlocking { QueueRepository(db).playLast(EpisodeRef(quick, "b")) }
        load(quick, "a")
        SleepTimer.set(SleepSetting.EndOfEpisode)
        player.seekTo(6_500)
        player.play()
        until("the end at the outro") { !player.playWhenReady }
        until("the played mark") { played(quick, "a") == true }
        assertEquals("a", guid)
        assertEquals(SleepSetting.Off, SleepTimer.setting.value)
    }

    @Test
    fun `jumping into the outro plays to the real end`() {
        load(quick, "a")
        player.seekTo(8_000)
        player.play()
        until("the outro to play") { player.currentPosition > 8_500 }
        assertTrue(player.isPlaying)
        assertFalse(played(quick, "a") == true)
        until("the real end") { player.playbackState == Player.STATE_ENDED }
        until("the played mark") { played(quick, "a") == true }
    }

    @Test
    fun `settings changed while it plays count from then on`() {
        load(plain, "c")
        assertNull(played(plain, "c"))
        runBlocking { db.podcasts().upsert(podcast(plain).copy(playbackSpeed = 2.0, skipOutroSec = 3)) }
        until("the new speed") { player.playbackParameters.speed == 2f }
        player.seekTo(6_500)
        player.play()
        until("the end at the outro") { played(plain, "c") == true }
        assertTrue(player.currentPosition < 9_000)
    }

    /** Chapters of [guid]: Hello, Sponsors from 2 s, The story from 5 s and Letters from 8 s. */
    private fun chapters(
        show: String,
        guid: String,
        vararg rules: String,
    ) = runBlocking {
        val json =
            listOf(0 to "Hello", 2_000 to "Sponsors", 5_000 to "The story", 8_000 to "Letters")
                .joinToString(",", "[", "]") { (start, title) -> """{"s":$start,"t":"$title"}""" }
        db.chapters().upsert(ChapterSetEntity(show, guid, ChapterSource.JSON, json, fetchedAt = Long.MAX_VALUE))
        LibraryRepository(db, FeedFetcher()).setSkipChapters(show, rules.toList())
    }

    /** Every place the player reports while the episode plays on to [until]. */
    private fun placesUntil(
        what: String,
        until: () -> Boolean,
    ): List<Long> {
        val places = mutableListOf<Long>()
        until(what) {
            places += player.currentPosition
            until()
        }
        return places
    }

    @Test
    fun `a chapter the show skips is left out when playing reaches it, each time`() {
        chapters(plain, "c", "sponsors")
        load(plain, "c")
        repeat(2) {
            player.seekTo(1_000)
            player.play()
            val places = placesUntil("the story") { player.currentPosition > 5_200 }
            assertTrue("$places", places.none { it in 2_500 until 5_000 })
        }
    }

    @Test
    fun `a chapter that was asked for plays, and the next one to skip does not`() {
        chapters(plain, "c", "sponsors", "letters")
        load(plain, "c")
        player.seekTo(2_000)
        player.play()
        val places = placesUntil("the story") { player.currentPosition > 5_200 }
        assertTrue("$places", places.count { it in 2_500 until 5_000 } > 10)
        until("the end at the last chapter") { played(plain, "c") == true }
        assertFalse(player.playWhenReady)
        assertTrue(player.currentPosition < 9_000)
    }

    @Test
    fun `an episode left inside a chapter to skip goes on after it, and rules made while it plays count`() {
        runBlocking { db.progress().upsert(ProgressEntity(plain, "c", 3, 10, played = false, changedAt = 0)) }
        chapters(plain, "c", "sponsors")
        load(plain, "c")
        player.play()
        until("the story") { player.currentPosition in 5_000..5_900 }
        runBlocking { LibraryRepository(db, FeedFetcher()).setSkipChapters(plain, listOf("The story")) }
        until("the letters") { player.currentPosition >= 8_000 }
    }

    @Test
    fun `an episode left inside a last chapter to skip plays on from there`() {
        runBlocking { db.progress().upsert(ProgressEntity(plain, "c", 8, 10, played = false, changedAt = 0)) }
        chapters(plain, "c", "letters")
        load(plain, "c")
        player.play()
        until("the letters to play") { player.currentPosition > 9_000 }
    }

    @Test
    fun `sleeping at the chapter's end stops there, not in the chapter after the one skipped`() {
        chapters(plain, "c", "sponsors")
        load(plain, "c")
        SleepTimer.set(SleepSetting.EndOfChapter)
        repeat(10) { turn() }
        player.play()
        until("the sleep") { !player.playWhenReady }
        assertTrue("${player.currentPosition}", player.currentPosition in 1_900..2_900)
        player.play()
        until("the story") { player.currentPosition >= 5_000 }
    }

    /** What the Mac heard in [guid]: an ad for each pair of places, in audio of [audioMs]. */
    private fun digest(
        show: String,
        guid: String,
        vararg ads: Pair<Long, Long>,
        audioMs: Long = 10_000,
        chapters: String = "",
    ) = runBlocking {
        val list = ads.joinToString(",") { (start, end) -> """{"startMs": $start, "endMs": $end}""" }
        val record =
            """{"podcastId": "$show", "episodeGuid": "$guid", "audioMs": $audioMs, "ads": [$list], "chapters": [$chapters]}"""
        db.digests().upsert(DigestEntity(show, guid, changedAt = audioMs, hasTranscript = false, recordJson = record))
    }

    private val inPlay get() = DigestInPlay.state.value

    @Test
    fun `an ad is left out when playing reaches it, and the screens hear of it`() {
        digest(plain, "c", 2_000L to 5_000L)
        app.skipsAds.value = true
        load(plain, "c")
        player.seekTo(1_000)
        player.play()
        val places = placesUntil("what follows") { player.currentPosition > 5_200 }
        assertTrue("$places", places.none { it in 2_500 until 5_000 })
        assertEquals(EpisodeRef(plain, "c"), inPlay.episode)
        assertEquals(5_000L, inPlay.skipped?.toMs)
        assertTrue(inPlay.skipped!!.isRecentAt(player.currentPosition))

        // The way back, which plays it.
        player.seekTo(inPlay.skipped!!.fromMs)
        val again = placesUntil("what follows, again") { player.currentPosition > 5_200 }
        assertTrue("$again", again.count { it in 2_500 until 5_000 } > 10)
    }

    @Test
    fun `without skipping an ad is only marked`() {
        digest(plain, "c", 2_000L to 5_000L)
        load(plain, "c")
        until("the marks") { inPlay.ads.size == 1 }
        player.seekTo(1_500)
        player.play()
        val places = placesUntil("what follows") { player.currentPosition > 5_200 }
        assertTrue("$places", places.count { it in 2_500 until 5_000 } > 10)
        assertNull(inPlay.skipped)
    }

    @Test
    fun `audio of another length has its ads elsewhere`() {
        digest(plain, "c", 2_000L to 5_000L, audioMs = 13_000, chapters = """{"startMs": 0, "title": "Hello"}""")
        app.skipsAds.value = true
        load(plain, "c")
        player.seekTo(1_500)
        player.play()
        val places = placesUntil("what follows") { player.currentPosition > 5_200 }
        assertTrue("$places", places.count { it in 2_500 until 5_000 } > 10)
        assertTrue(inPlay.ads.isEmpty() && inPlay.chapters.isEmpty())
    }

    @Test
    fun `ads at the end finish the episode`() {
        digest(plain, "c", 6_000L to 10_000L)
        app.skipsAds.value = true
        load(plain, "c")
        player.seekTo(5_000)
        player.play()
        until("the played mark") { played(plain, "c") == true }
        assertTrue("${player.currentPosition}", player.currentPosition < 7_000)
    }

    @Test
    fun `a digest that arrives while the episode plays counts, and the next episode does not inherit it`() {
        app.skipsAds.value = true
        load(plain, "c")
        player.play()
        until("sound") { player.isPlaying }
        digest(plain, "c", 3_000L to 6_000L)
        val places = placesUntil("what follows") { player.currentPosition > 6_200 }
        assertTrue("$places", places.none { it in 3_500 until 6_000 })
        load(quick, "a")
        until("the other episode") { inPlay.episode == EpisodeRef(quick, "a") }
        assertTrue(inPlay.ads.isEmpty())
        assertNull(inPlay.skipped)
    }

    @Test
    fun `chapters that the Mac made stand in for the publisher's, for the show's rules too`() {
        val made =
            listOf(0 to "Hello", 2_000 to "Letters", 5_000 to "Bees")
                .joinToString { (start, title) -> """{"startMs": $start, "title": "$title"}""" }
        digest(plain, "c", chapters = made)
        runBlocking { LibraryRepository(db, FeedFetcher()).setSkipChapters(plain, listOf("Letters")) }
        load(plain, "c")
        until("the chapters") { inPlay.chapters.size == 3 }
        player.seekTo(1_000)
        player.play()
        val places = placesUntil("the bees") { player.currentPosition > 5_200 }
        assertTrue("$places", places.none { it in 2_500 until 5_000 })
        assertNull(inPlay.skipped) // the show's own rule, not an ad
    }

    /** How long the first seven seconds of a silent episode take, on the player's clock. */
    private fun timeToTheOutro(sound: SoundSettings): Long {
        app.sound.value = sound
        runBlocking { db.podcasts().upsert(podcast(plain).copy(skipOutroSec = 3)) }
        load(plain, "c")
        turn()
        player.play()
        until("sound") { player.isPlaying }
        val start = SystemClock.elapsedRealtime()
        until("the end at the outro") { played(plain, "c") == true }
        return SystemClock.elapsedRealtime() - start
    }

    @Test
    fun `with trim silence a silent stretch goes by, and the outro behind it still ends the episode`() {
        val time = timeToTheOutro(SoundSettings(trimSilence = true, voiceBoost = true))
        assertTrue("$time ms", time < 4_000)
    }

    @Test
    fun `without it silence takes its time`() {
        val time = timeToTheOutro(SoundSettings(voiceBoost = true))
        assertTrue("$time ms", time > 6_000)
    }

    /** Ten seconds of silence: 8 kHz, mono, 16 bits. */
    private fun silence(name: String): File {
        val bytes = 10 * 8_000 * 2
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray()).putInt(36 + bytes).put("WAVEfmt ".toByteArray())
        header
            .putInt(16)
            .putShort(1)
            .putShort(1)
            .putInt(8_000)
            .putInt(16_000)
            .putShort(2)
            .putShort(16)
        header.put("data".toByteArray()).putInt(bytes)
        return folder.newFile("$name.wav").apply { writeBytes(header.array() + ByteArray(bytes)) }
    }

    private fun episode(
        show: String,
        guid: String,
    ) = EpisodeEntity(
        podcastId = show,
        guid = guid,
        title = "Episode $guid",
        publishedAt = null,
        enclosureUrl = silence(guid).toURI().toString(),
        enclosureType = null,
        enclosureLength = null,
        durationSec = 10,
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

    private fun podcast(id: String) =
        PodcastEntity(
            id = id,
            feedUrl = "https://feeds.example.com/$id.xml",
            title = "Show $id",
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
