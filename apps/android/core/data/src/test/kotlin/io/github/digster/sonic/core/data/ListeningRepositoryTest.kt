package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.RemovalEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class ListeningRepositoryTest {
    private lateinit var db: SonicDatabase
    private var now = 5_000_000L
    private lateinit var repo: ListeningRepository

    @Before
    fun setUp() =
        runTest {
            db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
            repo = ListeningRepository(db, Clock { now })
            db.podcasts().upsert(
                PodcastEntity(
                    id = "p",
                    feedUrl = "https://feeds.example.com/p.xml",
                    title = "Show",
                    author = null,
                    description = null,
                    imageUrl = "https://cdn.example.com/show.jpg",
                    link = null,
                    language = null,
                    explicit = null,
                    type = null,
                    playbackSpeed = 1.3,
                    subscribedAt = 0,
                    changedAt = 0,
                ),
            )
            db.episodes().upsert(
                listOf(episode("e1", audio = "https://media.example.com/e1.mp3"), episode("e2", audio = null)),
            )
        }

    @After
    fun tearDown() = db.close()

    private fun episode(
        guid: String,
        audio: String?,
    ) = EpisodeEntity(
        podcastId = "p",
        guid = guid,
        title = "Episode $guid",
        publishedAt = 0,
        enclosureUrl = audio,
        enclosureType = "audio/mpeg",
        enclosureLength = null,
        durationSec = 1800,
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

    @Test
    fun `a playable episode carries audio, artwork, speed and where to resume`() =
        runTest {
            val fresh = repo.playable("p", "e1")!!
            assertEquals("https://media.example.com/e1.mp3", fresh.audioUrl)
            assertEquals("https://cdn.example.com/show.jpg", fresh.artworkUrl) // the show's, as the episode has none
            assertEquals(1.3, fresh.show.playbackSpeed)
            assertEquals(0L, fresh.resumeAtSec)

            repo.saveProgress("p", "e1", positionSec = 600, durationSec = 1790, played = false)
            assertEquals(600L, repo.playable("p", "e1")!!.resumeAtSec)
            repo.saveProgress("p", "e1", positionSec = 0, durationSec = 1790, played = true)
            assertEquals(0L, repo.playable("p", "e1")!!.resumeAtSec) // a played episode starts again from the top

            assertNull(repo.playable("p", "e2")) // no audio
            assertNull(repo.playable("p", "nope"))
        }

    @Test
    fun `progress carries its change time, skips repeats and clears a removal marker`() =
        runTest {
            db.removals().upsert(RemovalEntity("progress", "p", "e1", removedAt = 1))
            repo.saveProgress("p", "e1", positionSec = 60, durationSec = null, played = false)
            val first = db.progress().get("p", "e1")!!
            assertEquals(now, first.changedAt)
            assertNull(first.durationSec) // not known yet: the player reports it once loaded
            assertTrue(db.removals().forKind("progress").isEmpty())

            now += 1000
            repo.saveProgress("p", "e1", positionSec = 60, durationSec = null, played = false)
            assertEquals(first.changedAt, db.progress().get("p", "e1")!!.changedAt) // nothing changed, nothing written

            repo.saveProgress("p", "e1", positionSec = 75, durationSec = 1790, played = false)
            assertEquals(now to 1790L, db.progress().get("p", "e1")!!.let { it.changedAt to it.durationSec })
        }

    @Test
    fun `each stretch of listening becomes one history entry`() =
        runTest {
            repo.recordListening("p", "e1", startedAtMillis = 1_000, listenedSec = 120, completed = false)
            repo.recordListening("p", "e1", startedAtMillis = 9_000, listenedSec = 300, completed = true)
            val entries = db.history().between(0, Long.MAX_VALUE)
            assertEquals(listOf(120L, 300L), entries.map { it.listenedSec })
            assertEquals(setOf("android"), entries.map { it.device }.toSet())
            assertEquals(2, entries.map { it.id }.toSet().size)
        }
}
