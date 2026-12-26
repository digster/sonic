package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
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
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter

/** What "recently updated" goes by. The same cases as the Mac's `LastUpdatedTests`. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class LastUpdatedTest {
    private lateinit var server: MockWebServer
    private lateinit var db: SonicDatabase
    private lateinit var library: LibraryRepository
    private val now = Instant.parse("2026-12-19T12:00:00Z").toEpochMilli()

    @Before
    fun setUp() {
        server = MockWebServer().apply { start() }
        db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
        library = LibraryRepository(db, FeedFetcher(OkHttpClient()), Clock { now })
    }

    @After
    fun tearDown() {
        db.close()
        server.close()
    }

    /** A feed of episodes, each with how many days ago it came out; null for one without a date. */
    private fun serve(vararg items: Pair<String, Int?>) {
        val body =
            items.joinToString("") { (guid, daysAgo) ->
                val date =
                    daysAgo?.let {
                        val day = Instant.ofEpochMilli(daysAgo(it)).atOffset(ZoneOffset.UTC)
                        "<pubDate>${DateTimeFormatter.RFC_1123_DATE_TIME.format(day)}</pubDate>"
                    }
                "<item><guid>$guid</guid><title>Episode $guid</title>${date.orEmpty()}" +
                    "<enclosure url=\"https://media.example.com/$guid.mp3\" type=\"audio/mpeg\" length=\"1\"/></item>"
            }
        val feed = """<?xml version="1.0"?><rss version="2.0"><channel><title>Test Show</title>$body</channel></rss>"""
        server.enqueue(
            MockResponse
                .Builder()
                .code(200)
                .body(feed)
                .build(),
        )
    }

    private suspend fun follow(path: String) =
        (library.subscribe(server.url(path).toString()) as SubscribeResult.Subscribed).podcastId

    private fun daysAgo(days: Int) = now - days * 86_400_000L

    private suspend fun lastUpdated() = library.observeLastUpdated().first()

    @Test
    fun `a show was updated when the latest episode in its feed came out`() =
        runTest {
            assertEquals(emptyMap<String, Long>(), lastUpdated())
            // Not in the order they came out in, as some feeds have them.
            serve("1" to 9, "3" to 2, "2" to 5)
            val a = follow("/a.xml")
            serve("1" to 4)
            val b = follow("/b.xml")
            assertEquals(mapOf(a to daysAgo(2), b to daysAgo(4)), lastUpdated())
        }

    @Test
    fun `an episode without a date counts from when it was first seen, and a show without episodes has none`() =
        runTest {
            serve("1" to null, "2" to 5)
            val undated = follow("/a.xml")
            serve()
            follow("/b.xml")
            assertEquals(mapOf(undated to now), lastUpdated())
        }

    @Test
    fun `an episode that left its feed does not count`() =
        runTest {
            serve("2" to 1, "1" to 5)
            val show = follow("/a.xml")
            serve("1" to 5)
            library.refresh(show)
            assertEquals(mapOf(show to daysAgo(5)), lastUpdated())
        }
}
