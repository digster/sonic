package io.github.digster.sonic.core.directory

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.Locale

/** A [WebClient] with canned answers by path; it records every request. */
class FakeWeb(
    private val failure: DirectoryException? = null,
) : WebClient {
    data class Request(
        val url: HttpUrl,
        val headers: Map<String, String>,
    )

    private val answers = mutableMapOf<String, WebResponse>()
    val requests = mutableListOf<Request>()

    /** Answers requests whose path is [path] (`/search`, `/lookup`, `/show/<id>`). */
    fun answer(
        path: String,
        body: String,
        status: Int = 200,
    ) {
        answers[path] = WebResponse(status, body.toByteArray())
    }

    override suspend fun get(
        url: HttpUrl,
        headers: Map<String, String>,
        maxBytes: Int,
    ): WebResponse {
        failure?.let { throw it }
        requests += Request(url, headers)
        return answers[url.encodedPath] ?: WebResponse(404, ByteArray(0))
    }
}

/** A directory answer with one show per (id, title). */
fun answer(vararg shows: Pair<Long, String>): String =
    shows.joinToString(",", prefix = """{"resultCount":${shows.size},"results":[""", postfix = "]}") { (id, title) ->
        """{"kind":"podcast","collectionId":$id,"collectionName":"$title","feedUrl":"https://feeds.example.com/$id.xml"}"""
    }

/** Fails the test unless [block] throws a [DirectoryException] of [kind]. */
inline fun expectFailure(
    kind: DirectoryException.Kind,
    block: () -> Unit,
): DirectoryException {
    try {
        block()
    } catch (error: DirectoryException) {
        assertEquals(kind, error.kind)
        return error
    }
    fail("expected a $kind failure")
    throw AssertionError()
}

class ItunesDirectoryTest {
    private fun directory(
        web: FakeWeb,
        window: RateWindow = RateWindow(),
        sleeps: MutableList<Long> = mutableListOf(),
    ) = ItunesDirectory(web, country = "CA", limit = 25, window = window, now = { 0 }, sleep = { sleeps += it })

    @Test
    fun `search asks for podcasts in the storefront, with + kept as a plus`() =
        runBlocking {
            val web = FakeWeb().apply { answer("/search", answer(1L to "C++ Weekly")) }
            assertEquals(listOf("C++ Weekly"), directory(web).search("C++ weekly").map { it.title })
            val url = web.requests.single().url
            assertEquals("itunes.apple.com", url.host)
            assertEquals("C++ weekly", url.queryParameter("term"))
            assertEquals("podcast", url.queryParameter("media"))
            assertEquals("podcast", url.queryParameter("entity"))
            assertEquals("25", url.queryParameter("limit"))
            assertEquals("CA", url.queryParameter("country"))
            assertTrue(url.encodedQuery!!, url.encodedQuery!!.contains("term=C%2B%2B%20weekly"))
        }

    @Test
    fun `an answer is remembered, so the same words in any case are asked once`() =
        runBlocking {
            val web = FakeWeb().apply { answer("/search", answer(1L to "Copper Hour")) }
            val finder = directory(web)
            finder.search("copper hour")
            finder.search("Copper Hour")
            assertEquals(1, web.requests.size)
        }

    @Test
    fun `a lookup gives the show with that id, or null`() =
        runBlocking {
            val web = FakeWeb().apply { answer("/lookup", answer(7L to "Paper Rockets")) }
            val finder = directory(web)
            assertEquals("Paper Rockets", finder.lookup(7)?.title)
            assertNull(finder.lookup(8)) // the answer is about another show
            assertEquals(
                "7",
                web.requests
                    .first()
                    .url
                    .queryParameter("id"),
            )
        }

    @Test
    fun `statuses become failures the screen can explain`() =
        runBlocking {
            mapOf(
                403 to DirectoryException.Kind.BUSY,
                429 to DirectoryException.Kind.BUSY,
                503 to DirectoryException.Kind.BUSY,
                500 to DirectoryException.Kind.FAILED,
                404 to DirectoryException.Kind.FAILED,
            ).forEach { (status, kind) ->
                val web = FakeWeb().apply { answer("/search", "", status) }
                expectFailure(kind) { directory(web).search("copper") }
            }
            val html = FakeWeb().apply { answer("/search", "<html>Service Unavailable</html>") }
            expectFailure(DirectoryException.Kind.UNREADABLE) { directory(html).search("copper") }
            Unit
        }

    @Test
    fun `the storefront is the region's two letters, else US`() {
        assertEquals("CA", ItunesDirectory.storefront(Locale.of("en", "CA")))
        assertEquals("FR", ItunesDirectory.storefront(Locale.of("fr", "FR")))
        assertEquals("US", ItunesDirectory.storefront(Locale.of("en", "001")))
        assertEquals("US", ItunesDirectory.storefront(Locale.of("en")))
    }

    @Test
    fun `requests over the limit wait for the window`() =
        runBlocking {
            val web = FakeWeb().apply { answer("/search", answer(1L to "One")) }
            val sleeps = mutableListOf<Long>()
            val finder = directory(web, RateWindow(limit = 2, periodMillis = 60_000), sleeps)
            finder.search("one")
            finder.search("two")
            finder.search("three") // the third in a minute waits
            assertEquals(listOf(60_000L), sleeps)
        }

    @Test
    fun `a wait that is cancelled sends nothing and gives its place back`() =
        runBlocking {
            val web = FakeWeb().apply { answer("/search", answer(1L to "One")) }
            val window = RateWindow(limit = 1, periodMillis = 60_000)
            val finder =
                ItunesDirectory(web, "US", 25, window, now = { 0 }, sleep = { throw CancellationException("typed on") })
            finder.search("one")
            try {
                finder.search("two")
                fail("expected the wait to be cancelled")
            } catch (_: CancellationException) {
            }
            assertEquals(1, web.requests.size)
            assertEquals(listOf(0L), window.reservations)
        }
}

class RateWindowTest {
    @Test
    fun `up to the limit goes at once, the next waits for the oldest to leave`() {
        val window = RateWindow(limit = 3, periodMillis = 60_000)
        assertEquals(0, window.reserve(0))
        assertEquals(0, window.reserve(1_000))
        assertEquals(0, window.reserve(2_000))
        assertEquals(57_000, window.reserve(3_000)) // goes at 60 s
        assertEquals(57_000, window.reserve(4_000)) // goes at 61 s
        assertEquals(0, window.reserve(200_000)) // long after, the window is empty again
        assertEquals(listOf(200_000L), window.reservations)
    }

    @Test
    fun `Apple's guidance is 20 a minute`() {
        val window = RateWindow()
        repeat(20) { assertEquals(0, window.reserve(it * 1_000L)) }
        assertEquals(40_000, window.reserve(20_000))
    }
}

class ShowFinderTest {
    private val showId = "2mTUnDkuKUkhiueKcVWoP0"

    private fun finder(web: FakeWeb) =
        ShowFinder(ItunesDirectory(web, "US", 25, RateWindow(), now = { 0 }, sleep = {}), WebSpotifyPages(web))

    @Test
    fun `words search the directory, nothing or one character asks nothing`() =
        runBlocking {
            val web = FakeWeb().apply { answer("/search", answer(1L to "Copper Hour", 2L to "Copper Hour Extra")) }
            val outcome = finder(web).find(SearchInput.classify("  copper   hour "))
            assertEquals(SearchOutcome.Origin.Search("copper hour"), (outcome as SearchOutcome.Shows).origin)
            assertEquals(listOf(1L, 2L), outcome.shows.map { it.id })
            val quiet = FakeWeb()
            assertEquals(SearchOutcome.Nothing, finder(quiet).find(SearchInput.classify("")))
            assertEquals(SearchOutcome.Nothing, finder(quiet).find(SearchInput.classify("q")))
            assertTrue(quiet.requests.isEmpty())
        }

    @Test
    fun `a feed address passes through without a request`() =
        runBlocking {
            val web = FakeWeb()
            assertEquals(
                SearchOutcome.Feed("https://example.com/rss"),
                finder(web).find(SearchInput.classify("feed://example.com/rss")),
            )
            assertTrue(web.requests.isEmpty())
        }

    @Test
    fun `an Apple Podcasts link looks its show up, one without a feed cannot be followed`() =
        runBlocking {
            val web = FakeWeb().apply { answer("/lookup", answer(1_500_000_001L to "Copper Hour")) }
            val outcome =
                finder(web).find(
                    SearchInput.classify(
                        "https://podcasts.apple.com/us/podcast/copper-hour/id1500000001?i=1000700000001",
                    ),
                )
            assertEquals(SearchOutcome.Origin.AppleLink, (outcome as SearchOutcome.Shows).origin)
            assertEquals(1_500_000_001L, outcome.shows.single().id)

            val noFeed = FakeWeb().apply { answer("/lookup", """{"results":[{"kind":"podcast","collectionId":5}]}""") }
            val unusable = finder(noFeed).find(SearchInput.Apple(5)) as SearchOutcome.Unusable
            assertTrue(unusable.reason.contains("no public feed"))
        }

    @Test
    fun `a Spotify show link reads the page in English, then searches for the show's name`() =
        runBlocking {
            val web =
                FakeWeb().apply {
                    answer(
                        "/show/$showId",
                        """<meta property="og:title" content="Copper Hour"><meta property="og:description" content="Podcast · Wren Audio · Stories">""",
                    )
                    answer("/search", answer(1L to "Copper Hour"))
                }
            val outcome = finder(web).find(SearchInput.classify("https://open.spotify.com/show/$showId?si=x"))
            assertEquals(
                SearchOutcome.Origin.Spotify(SpotifyShowName("Copper Hour", "Wren Audio")),
                (outcome as SearchOutcome.Shows).origin,
            )
            val page = web.requests.first()
            assertEquals("https://open.spotify.com/show/$showId".toHttpUrl(), page.url)
            assertEquals("en", page.headers["Accept-Language"])
            assertEquals(
                "Copper Hour",
                web.requests
                    .last()
                    .url
                    .queryParameter("term"),
            )
        }

    @Test
    fun `a Spotify episode link searches for its show, a page naming none says so, a missing one fails`() =
        runBlocking {
            val web =
                FakeWeb().apply {
                    answer("/episode/$showId", """<meta property="og:description" content="Copper Hour · Episode">""")
                    answer("/search", answer(1L to "Copper Hour"))
                    answer("/show/$showId", "<html><title>Oops</title></html>")
                }
            val episode = finder(web).find(SearchInput.SpotifyEpisode(showId)) as SearchOutcome.Shows
            assertEquals("Copper Hour", (episode.origin as SearchOutcome.Origin.Spotify).name.title)
            assertTrue(finder(web).find(SearchInput.SpotifyShow(showId)) is SearchOutcome.Unusable)
            val missing = FakeWeb()
            val error =
                expectFailure(DirectoryException.Kind.FAILED) { finder(missing).find(SearchInput.SpotifyShow(showId)) }
            assertTrue(error.message!!.contains("no show"))
        }

    @Test
    fun `links Sonic cannot use explain themselves without a request`() =
        runBlocking {
            listOf(
                "https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M",
                "https://podcasts.apple.com/us/browse",
                "ftp://example.com/rss",
            ).forEach { text ->
                val web = FakeWeb()
                val outcome = finder(web).find(SearchInput.classify(text))
                assertTrue(text, outcome is SearchOutcome.Unusable && outcome.reason.isNotEmpty())
                assertTrue(web.requests.isEmpty())
            }
        }

    @Test
    fun `no network is an offline failure`() =
        runBlocking {
            val web = FakeWeb(failure = OkHttpWebClient.directoryException(UnknownHostException("itunes.apple.com")))
            expectFailure(DirectoryException.Kind.OFFLINE) { finder(web).find(SearchInput.Terms("copper")) }
            Unit
        }
}

class OkHttpWebClientTest {
    @Test
    fun `it sends Sonic's user agent and the given headers, and returns any status`() =
        runBlocking {
            MockWebServer().use { server ->
                server.enqueue(
                    MockResponse
                        .Builder()
                        .code(418)
                        .body("teapot")
                        .build(),
                )
                server.start()
                val response = OkHttpWebClient().get(server.url("/page"), mapOf("Accept-Language" to "en"), 100)
                assertEquals(418, response.status)
                assertEquals("teapot", response.body.toString(Charsets.UTF_8))
                val request = server.takeRequest()
                assertEquals(OkHttpWebClient.USER_AGENT, request.headers["User-Agent"])
                assertEquals("en", request.headers["Accept-Language"])
                assertNull(request.headers["Cookie"])
            }
        }

    @Test
    fun `an answer over the size limit is refused`() =
        runBlocking {
            MockWebServer().use { server ->
                server.enqueue(
                    MockResponse
                        .Builder()
                        .body("A".repeat(101))
                        .build(),
                )
                server.start()
                expectFailure(
                    DirectoryException.Kind.UNREADABLE,
                ) { OkHttpWebClient().get(server.url("/big"), emptyMap(), 100) }
                Unit
            }
        }

    @Test
    fun `connection failures read as the listener would put them`() {
        assertEquals(DirectoryException.Kind.OFFLINE, OkHttpWebClient.directoryException(UnknownHostException()).kind)
        assertEquals(DirectoryException.Kind.FAILED, OkHttpWebClient.directoryException(SocketTimeoutException()).kind)
    }
}
