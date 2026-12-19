package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.data.opml.Opml
import io.github.digster.sonic.core.data.opml.OpmlException
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** The library against a real (in-memory) database and a local HTTP server. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class LibraryRepositoryTest {
    private lateinit var server: MockWebServer
    private lateinit var db: SonicDatabase
    private var now = 1_000_000L
    private lateinit var repo: LibraryRepository

    @Before
    fun setUp() {
        server = MockWebServer().apply { start() }
        db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
        repo = LibraryRepository(db, FeedFetcher(OkHttpClient()), Clock { now })
    }

    @After
    fun tearDown() {
        db.close()
        server.close()
    }

    private fun feed(vararg items: String): String =
        """<?xml version="1.0"?><rss version="2.0"><channel><title>Test Show</title>""" +
            items.joinToString("") { guid ->
                "<item><guid>$guid</guid><title>Episode $guid</title><pubDate>Tue, 15 Dec 2026 12:00:00 GMT</pubDate>" +
                    "<enclosure url=\"https://media.example.com/$guid.mp3\" type=\"audio/mpeg\" length=\"1\"/></item>"
            } + "</channel></rss>"

    private fun ok(
        body: String,
        etag: String? = null,
    ) = MockResponse
        .Builder()
        .code(200)
        .body(body)
        .apply { etag?.let { addHeader("ETag", it) } }
        .build()

    @Test
    fun `subscribe stores the show and its episodes`() =
        runTest {
            server.enqueue(ok(feed("a", "b")))
            val result = repo.subscribe(server.url("/feed.xml").toString())
            val id = (result as SubscribeResult.Subscribed).podcastId
            val podcast = db.podcasts().get(id)!!
            assertEquals("Test Show", podcast.title)
            assertEquals(now, podcast.changedAt)
            assertEquals(
                listOf("a", "b"),
                repo
                    .observeEpisodes(id)
                    .first()
                    .map { it.guid }
                    .sorted(),
            )
        }

    @Test
    fun `following the same show twice is refused, and a page that is not a feed fails`() =
        runTest {
            val url = server.url("/feed.xml").toString()
            server.enqueue(ok(feed("a")))
            server.enqueue(ok(feed("a")))
            repo.subscribe(url)
            assertTrue(repo.subscribe(url) is SubscribeResult.AlreadyFollowed)
            server.enqueue(ok("<html><body>no</body></html>"))
            assertTrue(repo.subscribe(server.url("/page").toString()) is SubscribeResult.Failed)
        }

    @Test
    fun `unsubscribe leaves a removal marker, and following again clears it`() =
        runTest {
            server.enqueue(ok(feed("a")))
            val id = (repo.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed).podcastId
            now += 1000
            repo.unsubscribe(id)
            assertNull(db.podcasts().get(id))
            assertTrue(repo.observeEpisodes(id).first().isEmpty())
            val marker = db.removals().forKind("subscriptions").single()
            assertEquals(id to now, marker.key1 to marker.removedAt)

            server.enqueue(ok(feed("a")))
            repo.subscribe(server.url("/feed.xml").toString())
            assertTrue(db.removals().forKind("subscriptions").isEmpty())
        }

    @Test
    fun `refresh keeps first-seen times, counts new episodes and marks dropped ones`() =
        runTest {
            server.enqueue(ok(feed("a", "b"), etag = "\"v1\""))
            val id = (repo.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed).podcastId
            val subscribedAt = now
            now += 60_000
            server.enqueue(ok(feed("b", "c"), etag = "\"v2\""))
            val result = repo.refresh(id)
            assertEquals(RefreshResult(id, newGuids = listOf("c")), result)
            server.takeRequest() // the subscribe
            assertEquals("\"v1\"", server.takeRequest().headers["If-None-Match"])
            val episodes = repo.observeEpisodes(id).first().associateBy { it.guid }
            assertEquals(subscribedAt, episodes.getValue("b").firstSeenAt)
            assertEquals(now, episodes.getValue("c").firstSeenAt)
            assertEquals(false, episodes.getValue("a").inFeed)
            assertEquals(subscribedAt, db.podcasts().get(id)!!.changedAt) // a refresh is not a change
        }

    @Test
    fun `an unchanged feed and a broken feed change nothing`() =
        runTest {
            server.enqueue(ok(feed("a"), etag = "\"v1\""))
            val id = (repo.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed).podcastId
            server.enqueue(MockResponse.Builder().code(304).build())
            assertEquals(RefreshResult(id), repo.refresh(id))
            server.enqueue(ok("<rss><channel><title>cut off"))
            assertEquals("not-xml", repo.refresh(id).error)
            assertEquals("not-xml", db.podcasts().get(id)!!.refreshError)
            assertEquals(1, repo.observeEpisodes(id).first().size)
        }

    @Test
    fun `a permanent redirect moves the show, a temporary one does not`() =
        runTest {
            server.enqueue(ok(feed("a")))
            val id = (repo.subscribe(server.url("/old.xml").toString()) as SubscribeResult.Subscribed).podcastId
            now += 1000
            server.enqueue(
                MockResponse
                    .Builder()
                    .code(302)
                    .addHeader("Location", "/elsewhere.xml")
                    .build(),
            )
            server.enqueue(ok(feed("a")))
            repo.refresh(id)
            assertTrue(
                db
                    .podcasts()
                    .get(id)!!
                    .feedUrl
                    .endsWith("/old.xml"),
            )
            server.enqueue(
                MockResponse
                    .Builder()
                    .code(301)
                    .addHeader("Location", "/new.xml")
                    .build(),
            )
            server.enqueue(ok(feed("a")))
            repo.refresh(id)
            val moved = db.podcasts().get(id)!!
            assertTrue(moved.feedUrl.endsWith("/new.xml"))
            assertEquals(now, moved.changedAt) // a move syncs
            assertEquals(id, moved.id) // the id stays
        }

    @Test
    fun `feed addresses are normalised`() {
        assertEquals("https://example.com/rss", LibraryRepository.normaliseFeedUrl(" example.com/rss "))
        assertEquals("https://example.com/rss", LibraryRepository.normaliseFeedUrl("feed://example.com/rss"))
        assertEquals("http://example.com/rss", LibraryRepository.normaliseFeedUrl("feed:http://example.com/rss"))
        assertEquals("https://example.com/rss", LibraryRepository.normaliseFeedUrl("itpc://example.com/rss"))
        assertNull(LibraryRepository.normaliseFeedUrl("ftp://example.com/rss"))
        assertNull(LibraryRepository.normaliseFeedUrl("two words"))
        assertNull(LibraryRepository.normaliseFeedUrl("   "))
    }

    @Test
    fun `OPML lists every feed once, folders included`() {
        val opml =
            """<?xml version="1.0"?><opml version="2.0"><head/><body>
            <outline text="Tech"><outline type="rss" text="One" xmlUrl="https://a.example.com/1"/></outline>
            <outline type="rss" title="Two" xmlUrl=" https://a.example.com/2 "/>
            <outline type="rss" text="One again" xmlUrl="https://a.example.com/1"/>
            <outline text="no feed"/></body></opml>"""
        val outlines = Opml.read(opml.toByteArray())
        assertEquals(listOf("https://a.example.com/1", "https://a.example.com/2"), outlines.map { it.feedUrl })
        assertEquals("Two", outlines[1].title)
        assertThrows(OpmlException::class.java) { Opml.read("<rss/>".toByteArray()) }
    }

    @Test
    fun `import follows each show and reports failures`() =
        runTest {
            server.enqueue(ok(feed("a")))
            server.enqueue(MockResponse.Builder().code(404).build())
            val opml =
                """<opml version="2.0"><body><outline xmlUrl="${server.url("/1.xml")}" text="Good"/>""" +
                    """<outline xmlUrl="${server.url("/2.xml")}" text="Gone"/></body></opml>"""
            val result = repo.importOpml(opml.toByteArray())
            assertEquals(1, result.subscribed)
            assertEquals("Gone", result.failed.single().first)
        }
}
