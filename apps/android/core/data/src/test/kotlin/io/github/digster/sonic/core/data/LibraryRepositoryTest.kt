package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.data.opml.Opml
import io.github.digster.sonic.core.data.opml.OpmlException
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.QueueDispatcher
import mockwebserver3.RecordedRequest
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
import java.io.File
import java.time.Instant
import java.util.concurrent.ConcurrentHashMap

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
    fun `a preview reads the show and its episodes newest first, and stores nothing`() =
        runTest {
            val body =
                """<?xml version="1.0"?><rss version="2.0"><channel><title>Test Show</title>""" +
                    "<item><guid>old</guid><title>Old</title><pubDate>Mon, 07 Dec 2026 12:00:00 GMT</pubDate></item>" +
                    "<item><guid>undated</guid><title>Undated</title></item>" +
                    "<item><guid>new</guid><title>New</title><pubDate>Tue, 15 Dec 2026 12:00:00 GMT</pubDate>" +
                    "<itunes:duration xmlns:itunes=\"http://www.itunes.com/dtds/podcast-1.0.dtd\">" +
                    "45:00</itunes:duration>" +
                    "</item></channel></rss>"
            server.enqueue(ok(body))
            val url = server.url("/feed.xml").toString()
            val preview = (repo.preview(url) as PreviewResult.Preview).preview
            assertEquals("Test Show", preview.title)
            assertEquals(url, preview.feedUrl)
            assertEquals(listOf("new", "old", "undated"), preview.episodes.map { it.key })
            assertEquals(2700L, preview.episodes[0].durationSec)
            assertTrue(db.podcasts().all().isEmpty())
            // The show's id is the one following gives it.
            server.enqueue(ok(body))
            assertEquals(preview.podcastId, (repo.subscribe(url) as SubscribeResult.Subscribed).podcastId)
        }

    @Test
    fun `a preview that fails says why`() =
        runTest {
            server.enqueue(ok("<html><body>no</body></html>"))
            assertEquals(
                PreviewResult.Failed("That page is not a podcast feed."),
                repo.preview(server.url("/page").toString()),
            )
            assertEquals(PreviewResult.Failed("That is not a web address."), repo.preview("ftp://example.com"))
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
    fun `Home's recent episodes are the last 30 days of followed shows, still in their feeds`() =
        runTest {
            // A real date: the window is counted back from now.
            now = Instant.parse("2026-12-19T12:00:00Z").toEpochMilli()
            val feedOf = { items: List<Pair<String, String?>> ->
                """<?xml version="1.0"?><rss version="2.0"><channel><title>Dated Show</title>""" +
                    items.joinToString("") { (guid, date) ->
                        "<item><guid>$guid</guid><title>Episode $guid</title>" +
                            (date?.let { "<pubDate>$it</pubDate>" } ?: "") +
                            "<enclosure url=\"https://media.example.com/$guid.mp3\" type=\"audio/mpeg\" length=\"1\"/></item>"
                    } + "</channel></rss>"
            }
            val items =
                listOf(
                    "newest" to "Fri, 18 Dec 2026 06:00:00 GMT",
                    "edge" to "Thu, 19 Nov 2026 12:00:00 GMT", // exactly 30 days back: still in
                    "stale" to "Thu, 19 Nov 2026 11:59:59 GMT", // a second older: out
                    "old" to "Mon, 01 Jan 2024 08:00:00 GMT",
                    "undated" to null, // judged by when Sonic first saw it (now)
                )
            server.enqueue(ok(feedOf(items)))
            val id = (repo.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed).podcastId
            assertEquals(listOf("undated", "newest", "edge"), repo.observeRecent().first().map { it.guid })

            // An episode the feed dropped leaves Home; the rest stay.
            server.enqueue(ok(feedOf(items.filterNot { it.first == "newest" })))
            repo.refresh(id)
            assertEquals(listOf("undated", "edge"), repo.observeRecent().first().map { it.guid })

            // An unfollowed show leaves nothing behind.
            repo.unsubscribe(id)
            assertTrue(repo.observeRecent().first().isEmpty())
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

    /** Answers with [response] once [meanwhile] has run: what else happens while a feed is on its way. */
    private fun answerAfter(
        response: MockResponse,
        meanwhile: suspend () -> Unit,
    ) {
        server.dispatcher =
            object : Dispatcher() {
                override fun dispatch(request: RecordedRequest): MockResponse {
                    runBlocking { meanwhile() }
                    return response
                }
            }
    }

    @Test
    fun `what is chosen for a show while its feed is being read stays`() =
        runTest {
            server.enqueue(ok(feed("a"), etag = "1"))
            val id = (repo.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed).podcastId
            val answers =
                listOf(
                    ok(feed("a", "b")),
                    MockResponse.Builder().code(304).build(),
                    MockResponse.Builder().code(500).build(),
                )
            answers.forEachIndexed { index, answer ->
                now += 1000
                val speed = 1.5 + index / 10.0
                answerAfter(answer) { repo.setShowSettings(id, ShowSettings(playbackSpeed = speed)) }
                repo.refresh(id)
                val show = db.podcasts().get(id)!!
                assertEquals(speed, show.playbackSpeed!!, 0.0)
                assertEquals(now, show.changedAt)
                assertEquals(now, show.lastRefreshAt)
            }
        }

    @Test
    fun `a show unfollowed while its feed is being read stays unfollowed`() =
        runTest {
            val answers =
                listOf(
                    ok(feed("a", "b")),
                    MockResponse.Builder().code(304).build(),
                    MockResponse.Builder().code(500).build(),
                )
            for (answer in answers) {
                server.dispatcher = QueueDispatcher().apply { enqueue(ok(feed("a"))) }
                val id = (repo.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed).podcastId
                answerAfter(answer) { repo.unsubscribe(id) }
                assertEquals("not followed", repo.refresh(id).error)
                assertNull(db.podcasts().get(id))
                assertNull(db.episodes().get(id, "b"))
            }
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
    fun `refresh all checks every show at once and reports what each found`() =
        runTest {
            val feeds = ConcurrentHashMap(mapOf("/a.xml" to feed("a1"), "/b.xml" to feed("b1")))
            server.dispatcher =
                object : Dispatcher() {
                    override fun dispatch(request: RecordedRequest) = ok(feeds.getValue(request.url.encodedPath))
                }
            val a = (repo.subscribe(server.url("/a.xml").toString()) as SubscribeResult.Subscribed).podcastId
            val b = (repo.subscribe(server.url("/b.xml").toString()) as SubscribeResult.Subscribed).podcastId
            feeds["/a.xml"] = feed("a1", "a2", "a3")
            val results = repo.refreshAll(parallel = 2).associateBy { it.podcastId }
            assertEquals(setOf(a, b), results.keys)
            assertEquals(setOf("a2", "a3"), results.getValue(a).newGuids.toSet())
            assertEquals(emptyList<String>(), results.getValue(b).newGuids)
        }

    @Test
    fun `new episodes worth telling about are the recent ones, with the show's own choices`() =
        runTest {
            val dated = { items: List<Pair<String, String?>> ->
                """<?xml version="1.0"?><rss version="2.0"><channel><title>Dated Show</title>""" +
                    items.joinToString("") { (guid, date) ->
                        "<item><guid>$guid</guid><title>Episode $guid</title>" +
                            (date?.let { "<pubDate>$it</pubDate>" } ?: "") +
                            "<enclosure url=\"https://media.example.com/$guid.mp3\" type=\"audio/mpeg\" length=\"1\"/></item>"
                    } + "</channel></rss>"
            }
            server.enqueue(ok(dated(listOf("old" to "Mon, 01 Jan 2024 08:00:00 GMT"))))
            val id = (repo.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed).podcastId
            server.enqueue(
                ok(
                    dated(
                        listOf(
                            "old" to "Mon, 01 Jan 2024 08:00:00 GMT",
                            "fresh" to "Fri, 18 Dec 2026 06:00:00 GMT",
                            "rekeyed" to "Tue, 02 Jan 2024 08:00:00 GMT", // an old episode under a new key
                            "undated" to null,
                        ),
                    ),
                ),
            )
            val results = listOf(repo.refresh(id))
            val since = Instant.parse("2026-12-12T00:00:00Z").toEpochMilli()
            val found = repo.newEpisodes(results, publishedSince = since).single()
            assertEquals(listOf("fresh", "undated"), found.episodes.map { it.guid })
            assertEquals("Dated Show", found.podcastTitle)
            assertNull(found.notify)

            repo.setShowSettings(id, ShowSettings(notifyNewEpisodes = false, autoDownload = "latest"))
            val again = repo.newEpisodes(results, publishedSince = since).single()
            assertEquals(false, again.notify)
            assertEquals("latest", again.autoDownload)
            // An undated episode cannot be judged old, so it always counts.
            assertEquals(
                listOf("undated"),
                repo
                    .newEpisodes(results, publishedSince = Long.MAX_VALUE)
                    .single()
                    .episodes
                    .map { it.guid },
            )
        }

    @Test
    fun `a show's own choices stamp its subscription only when they change`() =
        runTest {
            server.enqueue(ok(feed("a")))
            val id = (repo.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed).podcastId
            now += 1000
            repo.setShowSettings(id, ShowSettings(notifyNewEpisodes = true))
            assertEquals(now, db.podcasts().get(id)!!.changedAt)
            assertEquals(true, db.podcasts().get(id)!!.notifyNewEpisodes)
            now += 1000
            repo.setShowSettings(id, ShowSettings(notifyNewEpisodes = true))
            assertEquals(now - 1000, db.podcasts().get(id)!!.changedAt)
        }

    @Test
    fun `people, support links and recommended shows are kept, and an episode's own come first`() =
        runTest {
            val file = File(System.getProperty("sonic.repoRoot")!!, "fixtures/feeds/cases/people-and-support.xml")
            server.enqueue(ok(file.readText()))
            val id = (repo.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed).podcastId
            val show = Credits.decode(db.podcasts().get(id)!!.creditsJson)
            assertEquals(listOf("Ada & Co", "Ben Example", "Cleo Example"), show.people.map { it.name })
            assertEquals("https://slowlathe.example.org/ada.jpg", show.people.first().imageUrl)
            assertEquals(listOf("Support the show!", null), show.funding.map { it.text })
            assertEquals(listOf(null, "Tin & Zinc"), show.recommended.map { it.title })

            val guest = Credits.decode(db.episodes().get(id, "sl-2")!!.creditsJson).orOf(show)
            assertEquals(listOf("host", "guest"), guest.people.map { it.role })
            assertEquals(listOf("Back this episode"), guest.funding.map { it.text })
            assertNull(db.episodes().get(id, "sl-1")!!.creditsJson)
            assertEquals(show.people, Credits.decode(null).orOf(show).people)
        }

    @Test
    fun `a show is named from the top of its feed, which is not read further`() =
        runTest {
            val top = """<rss version="2.0"><channel><title>Copper</title>"""
            // Cut in the middle of an episode: the rest of the feed does not matter.
            server.enqueue(ok("$top\n<item>\n<title>One</ti"))
            val head = repo.previewHead(server.url("/a.xml").toString()) as PreviewResult.Preview
            assertEquals("Copper" to 0, head.preview.title to head.preview.episodes.size)
            server.enqueue(ok("$top<itemised/></channel></rss>"))
            assertEquals(
                "Copper",
                (repo.previewHead(server.url("/b.xml").toString()) as PreviewResult.Preview).preview.title,
            )
            server.enqueue(MockResponse(code = 404))
            assertTrue(repo.previewHead(server.url("/c.xml").toString()) is PreviewResult.Failed)
        }

    @Test
    fun `a show's settings are kept within the contract's limits`() =
        runTest {
            server.enqueue(ok(feed("a")))
            val id = (repo.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed).podcastId
            repo.setShowSettings(id, ShowSettings(1.7f.toDouble(), skipIntroSec = 0, skipOutroSec = 6000))
            assertEquals(ShowSettings(1.7, skipOutroSec = 600), ShowSettings(db.podcasts().get(id)!!))
            repo.setShowSettings(id, ShowSettings(9.0, skipIntroSec = -5))
            assertEquals(ShowSettings(3.0), ShowSettings(db.podcasts().get(id)!!))
            repo.setShowSettings("no such show", ShowSettings(2.0))
        }

    @Test
    fun `the chapters a show skips are cleaned, kept beside what a newer version wrote, and can go again`() =
        runTest {
            server.enqueue(ok(feed("a")))
            val id = (repo.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed).podcastId
            val newer = """{"later": 1, "settings": {"later": 2}}"""
            db.podcasts().upsert(db.podcasts().get(id)!!.copy(extrasJson = newer))

            suspend fun settings() = ShowSettings(db.podcasts().get(id)!!)
            val long = "a".repeat(300)
            repo.setSkipChapters(id, listOf(" Sponsors\n", "Sponsors", "–!", "", "A  word", long))
            assertEquals(listOf("Sponsors", "A word", long.take(200)), settings().skipChapters)
            repo.setShowSettings(id, settings().copy(playbackSpeed = 1.5))
            assertEquals(3, settings().skipChapters.size)
            repo.setShowSettings(id, ShowSettings())
            assertEquals(ShowSettings(), settings())
            assertEquals(
                2,
                db
                    .podcasts()
                    .get(id)!!
                    .extrasJson!!
                    .split("later")
                    .size - 1,
            )
        }

    @Test
    fun `a speed from the player goes to a show with its own, and to no other`() =
        runTest {
            server.enqueue(ok(feed("a")))
            val id = (repo.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed).podcastId
            assertEquals(false, repo.setOwnSpeed(id, 1.5))
            assertNull(db.podcasts().get(id)!!.playbackSpeed)
            repo.setShowSettings(id, ShowSettings(1.2, skipIntroSec = 30))
            assertEquals(true, repo.setOwnSpeed(id, 1.5))
            assertEquals(ShowSettings(1.5, skipIntroSec = 30), ShowSettings(db.podcasts().get(id)!!))
            assertEquals(false, repo.setOwnSpeed("no such show", 1.5))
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

    @Test
    fun `the followed shows are exported`() =
        runTest {
            server.enqueue(ok(feed("a")))
            val address = server.url("/1.xml").toString()
            repo.subscribe(address)
            assertEquals(listOf(address), Opml.read(repo.exportOpml().toByteArray()).map { it.feedUrl })
        }
}
