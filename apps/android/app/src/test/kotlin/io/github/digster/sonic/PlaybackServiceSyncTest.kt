package io.github.digster.sonic

import android.app.Application
import android.os.Bundle
import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.session.MediaSession
import io.github.digster.sonic.core.data.DigestRepository
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.QueueRepository
import io.github.digster.sonic.core.data.chapters.ChaptersRepository
import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.ProgressEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.playback.FakeSpeakers
import io.github.digster.sonic.core.playback.PlaybackEnvironment
import io.github.digster.sonic.core.playback.PlaybackService
import io.github.digster.sonic.core.playback.SoundSettings
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ServiceController
import org.robolectric.annotation.Config

/** Gives the service a library of the test's own. */
class PlaybackTestApplication :
    Application(),
    PlaybackEnvironment.Provider {
    val database: SonicDatabase by lazy { SonicDatabase.inMemory(this) }

    /** Buffered, as the coordinator's is: the service listens on the thread the test emits from. */
    val synced = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    /** The speed chosen last, as Settings keeps it. */
    val speed = MutableStateFlow(1.0)
    val sound = MutableStateFlow(SoundSettings())
    val skipsAds = MutableStateFlow(false)
    val speakers = FakeSpeakers()
    override val playbackEnvironment by lazy {
        PlaybackEnvironment(
            ListeningRepository(database),
            QueueRepository(database),
            ChaptersRepository(database),
            DigestRepository(database),
            synced = synced,
            speed = speed,
            sound = sound,
            skipsAds = skipsAds,
            speakers = speakers,
        )
    }
}

/**
 * The real playback service and player over a real database: an episode sits
 * paused while sync brings the place another device left it at. That place must
 * survive everything the service saves.
 */
@OptIn(UnstableApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = PlaybackTestApplication::class)
class PlaybackServiceSyncTest {
    private val app = RuntimeEnvironment.getApplication() as PlaybackTestApplication
    private val db get() = app.database
    private val show = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    private lateinit var service: ServiceController<PlaybackService>
    private lateinit var player: Player
    private var closed = false

    @Before
    fun setUp() {
        runBlocking {
            db.podcasts().upsert(podcast())
            db.episodes().upsert(listOf(episode("a"), episode("b")))
            db.progress().upsert(progress("a", 600, changedAt = 1_000))
        }
        service = Robolectric.buildService(PlaybackService::class.java).create()
        val screens =
            MediaSession.ControllerInfo
                .createTestOnlyControllerInfo(app.packageName, 0, 0, 0, 0, true, Bundle.EMPTY, false)
        player = service.get().onGetSession(screens)!!.player
        // As the session does for the app: the episode at its saved place, paused.
        player.setMediaItem(item("a"), 600_000)
        settle()
    }

    @After
    fun tearDown() {
        close()
        db.close()
    }

    /** Ends the service, once: a second session could not open while this one is. */
    private fun close() {
        if (closed) return
        closed = true
        service.destroy()
    }

    private fun item(guid: String) =
        MediaItem
            .Builder()
            .setMediaId("$show/$guid")
            .setUri("https://media.example.com/$guid.mp3")
            .build()

    /** Lets the service's coroutines and the database's threads finish. */
    private fun settle() =
        repeat(20) {
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(10)
        }

    private fun progress(
        guid: String,
        positionSec: Long,
        changedAt: Long,
        played: Boolean = false,
    ) = ProgressEntity(show, guid, positionSec, 1_800, played, changedAt)

    /** Another device's progress, as applying a sync writes it. */
    private fun arrives(
        positionSec: Long,
        played: Boolean = false,
    ) = runBlocking { db.progress().upsert(progress("a", positionSec, changedAt = 2_000, played)) }

    private fun synced() {
        check(app.synced.tryEmit(Unit))
        settle()
    }

    private fun saved() = runBlocking { db.progress().get(show, "a")!! }

    @Test
    fun `the paused episode moves to the synced place, and nothing is saved for it`() {
        arrives(1_200)
        synced()

        assertEquals(1_200_000, player.currentPosition)
        assertEquals(progress("a", 1_200, changedAt = 2_000), saved())

        // The listener's own jump still is.
        player.seekTo(90_000)
        settle()
        assertEquals(90, saved().positionSec)
    }

    @Test
    fun `closing the service keeps the synced place, even before it was moved there`() {
        arrives(1_200)
        close()
        assertEquals(progress("a", 1_200, changedAt = 2_000), saved())
    }

    @Test
    fun `an episode finished on another device stays played when the service closes`() {
        arrives(0, played = true)
        synced()
        assertEquals(0, player.currentPosition)
        close()
        assertEquals(progress("a", 0, changedAt = 2_000, played = true), saved())
    }

    private fun episode(guid: String) =
        EpisodeEntity(
            podcastId = show,
            guid = guid,
            title = "Episode $guid",
            publishedAt = null,
            enclosureUrl = "https://media.example.com/$guid.mp3",
            enclosureType = null,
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
