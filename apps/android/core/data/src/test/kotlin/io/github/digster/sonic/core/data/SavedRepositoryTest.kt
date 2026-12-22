package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.PlaylistEntity
import io.github.digster.sonic.core.data.db.PlaylistItemEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
class SavedRepositoryTest {
    private lateinit var db: SonicDatabase
    private var now = 1_000_000L
    private lateinit var saved: SavedRepository
    private val show = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    private val a = EpisodeRef(show, "a")

    @Before
    fun setUp() =
        runTest {
            db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
            saved = SavedRepository(db, Clock { now })
            db.podcasts().upsert(
                PodcastEntity(
                    id = show,
                    feedUrl = "https://feeds.example.com/show.xml",
                    title = "Harbour Lights",
                    author = null,
                    description = null,
                    imageUrl = "https://cdn.example.com/show.jpg",
                    link = null,
                    language = null,
                    explicit = null,
                    type = null,
                    subscribedAt = 0,
                    changedAt = 0,
                ),
            )
            db.episodes().upsert(
                listOf(
                    EpisodeEntity(
                        podcastId = show,
                        guid = "a",
                        title = "Episode a",
                        publishedAt = 5,
                        enclosureUrl = "https://media.example.com/a.mp3",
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
                    ),
                ),
            )
        }

    @After
    fun tearDown() = db.close()

    @Test
    fun `saving stamps the record and keeps the episode's details for other devices`() =
        runTest {
            assertFalse(saved.isSaved(a).first())
            saved.save(a)
            assertTrue(saved.isSaved(a).first())
            val record = db.saved().get(show, "a")!!
            assertEquals(now, record.savedAt)
            assertEquals(now, record.changedAt)
            assertEquals("Episode a", record.title)
            assertEquals("Harbour Lights", record.podcastTitle)
            assertEquals("https://feeds.example.com/show.xml", record.feedUrl)
            assertEquals("https://media.example.com/a.mp3", record.enclosureUrl)
            assertEquals(1800L, record.durationSec)

            now += 1000
            saved.save(a) // already saved: nothing changes
            assertEquals(now - 1000, db.saved().get(show, "a")!!.changedAt)
        }

    @Test
    fun `unsaving leaves a removal marker, and saving again clears it`() =
        runTest {
            saved.save(a)
            now += 1000
            saved.unsave(a)
            assertNull(db.saved().get(show, "a"))
            assertEquals(listOf(now), db.removals().forKind("saved").map { it.removedAt })
            saved.unsave(a) // not saved: nothing to mark
            assertEquals(1, db.removals().forKind("saved").size)
            saved.setSaved(a, true)
            assertTrue(db.removals().forKind("saved").isEmpty())
        }

    @Test
    fun `the saved list is newest first and fills in from caches`() =
        runTest {
            val stranger = EpisodeRef("00000000-0000-4000-8000-000000000001", "news-1")
            db.playlists().upsert(PlaylistEntity("p", "Commute", 0, 0))
            db.playlists().insertItems(
                listOf(
                    PlaylistItemEntity(
                        "p",
                        0,
                        stranger.podcastId,
                        stranger.guid,
                        title = "Monday's news",
                        podcastTitle = "Podnews",
                        feedUrl = "https://feeds.example.com/news.xml",
                        enclosureUrl = "https://media.example.com/news.mp3",
                        publishedAt = 7,
                        durationSec = 600,
                    ),
                ),
            )
            saved.save(a)
            now += 1000
            saved.save(stranger)
            val rows = saved.observeAll().first()
            assertEquals(listOf("news-1", "a"), rows.map { it.guid })
            assertEquals("Monday's news", rows[0].title)
            assertEquals("Podnews", rows[0].podcastTitle)
            assertEquals(600L, rows[0].durationSec)
            assertEquals("https://cdn.example.com/show.jpg", rows[1].podcastImageUrl)
            // The date and the show's feed go along too: how it could be followed later.
            val record = db.saved().get(stranger.podcastId, stranger.guid)!!
            assertEquals(7L, record.publishedAt)
            assertEquals("https://feeds.example.com/news.xml", record.feedUrl)
        }
}
