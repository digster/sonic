package io.github.digster.sonic.core.data.chapters

import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.Chapter
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class ChaptersRepositoryTest {
    private lateinit var server: MockWebServer
    private lateinit var db: SonicDatabase
    private lateinit var chapters: ChaptersRepository
    private var now = 1_000_000L
    private val show = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    private val a = EpisodeRef(show, "a")

    private val file =
        """
        {
          "version": "1.2.0",
          "chapters": [
            {"startTime": 0, "title": "Intro"},
            {"startTime": 62.5, "title": "Interview", "url": "https://example.com/guest", "img": "https://example.com/g.jpg"},
            {"startTime": 300, "title": "Artwork change only", "toc": false},
            {"startTime": 600, "title": "Wrap", "url": "javascript:alert(1)"}
          ]
        }
        """.trimIndent()

    @Before
    fun setUp() =
        runTest {
            server = MockWebServer().apply { start() }
            db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
            chapters = ChaptersRepository(db, OkHttpClient(), Clock { now })
            db.episodes().upsert(listOf(episode(chaptersUrl = server.url("/chapters.json").toString())))
        }

    @After
    fun tearDown() {
        db.close()
        server.close()
    }

    private fun episode(chaptersUrl: String?) =
        EpisodeEntity(
            podcastId = show,
            guid = "a",
            title = "Episode a",
            publishedAt = 0,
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
            chaptersUrl = chaptersUrl,
            firstSeenAt = 0,
        )

    @Test
    fun `a podcast chapters file is read as the namespace describes`() {
        val read = ChapterCodec.parsePodcastChapters("\uFEFF" + file)
        assertEquals(listOf("Intro", "Interview", "Wrap"), read.map { it.title })
        assertEquals(62_500L, read[1].startMs) // fractional seconds
        assertEquals("https://example.com/guest", read[1].url)
        assertEquals("https://example.com/g.jpg", read[1].imageUrl)
        assertEquals(null, read[2].url) // only web links are kept
    }

    @Test
    fun `an unreadable chapters file has no chapters`() {
        assertEquals(emptyList<Chapter>(), ChapterCodec.parsePodcastChapters("<html>not json</html>"))
        assertEquals(emptyList<Chapter>(), ChapterCodec.parsePodcastChapters("""{"chapters": "none"}"""))
        assertEquals(
            listOf(1_000L),
            ChapterCodec
                .parsePodcastChapters(
                    """{"chapters": [{"title": "no start"}, {"startTime": 1}]}""",
                ).map { it.startMs },
        )
    }

    @Test
    fun `the cache encoding round-trips`() {
        val list = listOf(Chapter(0, "Intro"), Chapter(62_500, "Interview", "https://example.com", null))
        assertEquals(list, ChapterCodec.decode(ChapterCodec.encode(list)))
    }

    @Test
    fun `the file is fetched once and its chapters are kept`() =
        runTest {
            server.enqueue(MockResponse.Builder().body(file).build())
            chapters.ensure(a)
            chapters.ensure(a)
            assertEquals(1, server.requestCount)
            assertEquals(listOf("Intro", "Interview", "Wrap"), chapters.observe(a).first().map { it.title })
        }

    @Test
    fun `a failed fetch is remembered, and tried again a day later`() =
        runTest {
            server.enqueue(MockResponse.Builder().code(404).build())
            chapters.ensure(a)
            chapters.ensure(a)
            assertEquals(1, server.requestCount)
            assertEquals(emptyList<Chapter>(), chapters.observe(a).first())

            now += TimeUnit.DAYS.toMillis(1)
            server.enqueue(MockResponse.Builder().body(file).build())
            chapters.ensure(a)
            assertEquals(3, chapters.get(a).size)
        }

    @Test
    fun `chapters inside the audio file count until the JSON file gives its own`() =
        runTest {
            db.episodes().upsert(listOf(episode(chaptersUrl = null)))
            chapters.saveEmbedded(a, listOf(Chapter(30_000, "Second"), Chapter(0, "First")))
            assertEquals(listOf("First", "Second"), chapters.get(a).map { it.title })

            db.episodes().upsert(listOf(episode(chaptersUrl = server.url("/chapters.json").toString())))
            server.enqueue(MockResponse.Builder().body(file).build())
            chapters.ensure(a)
            assertEquals(listOf("Intro", "Interview", "Wrap"), chapters.get(a).map { it.title })
            chapters.saveEmbedded(a, listOf(Chapter(0, "First"))) // the JSON file's chapters stay
            assertEquals(3, chapters.get(a).size)
        }

    @Test
    fun `an empty JSON file does not hide chapters from the audio file`() =
        runTest {
            chapters.saveEmbedded(a, listOf(Chapter(0, "First")))
            server.enqueue(MockResponse.Builder().body("""{"chapters": []}""").build())
            chapters.ensure(a)
            assertEquals(listOf("First"), chapters.get(a).map { it.title })
        }

    @Test
    fun `an episode whose feed names no file has nothing to fetch`() =
        runTest {
            db.episodes().upsert(listOf(episode(chaptersUrl = null)))
            chapters.ensure(a)
            assertEquals(0, server.requestCount)
        }
}
