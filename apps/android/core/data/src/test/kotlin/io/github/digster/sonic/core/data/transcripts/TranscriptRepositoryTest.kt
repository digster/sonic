package io.github.digster.sonic.core.data.transcripts

import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.SubscribeResult
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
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

/** Transcripts from the feed to the page: chosen, fetched once, kept, and gone with their show. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class TranscriptRepositoryTest {
    private lateinit var server: MockWebServer
    private lateinit var db: SonicDatabase
    private lateinit var library: LibraryRepository
    private lateinit var transcripts: TranscriptRepository
    private val asked = mutableListOf<String>()

    /** What the server has, by path. */
    private val files = mutableMapOf<String, String>()

    @Before
    fun setUp() {
        server =
            MockWebServer().apply {
                dispatcher =
                    object : Dispatcher() {
                        override fun dispatch(request: RecordedRequest): MockResponse {
                            val path = request.url.encodedPath
                            asked += path
                            val body = files[path] ?: return MockResponse.Builder().code(503).build()
                            return MockResponse.Builder().body(body).build()
                        }
                    }
                start()
            }
        db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
        val fetcher = FeedFetcher(OkHttpClient())
        library = LibraryRepository(db, fetcher)
        transcripts = TranscriptRepository(db, fetcher)
    }

    @After
    fun tearDown() {
        db.close()
        server.close()
    }

    private fun feed(vararg paths: String) =
        """<?xml version="1.0"?><rss version="2.0" xmlns:podcast="https://podcastindex.org/namespace/1.0">""" +
            "<channel><title>Show</title><item><guid>a</guid><title>A</title>" +
            paths.joinToString("") { """<podcast:transcript url="${server.url(it)}" type="text/plain"/>""" } +
            "</item></channel></rss>"

    private suspend fun follow(vararg paths: String): EpisodeRef {
        files["/feed.xml"] = feed(*paths)
        val followed = library.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed
        asked.clear()
        return EpisodeRef(followed.podcastId, "a")
    }

    @Test
    fun `a transcript is fetched when it is opened, and kept`() =
        runTest {
            files["/a.txt"] = "00:01\nAda: Hello.\n\n00:02\nBen: Hi.\n\n00:03\nAda: So.\n\n00:04\nBen: Yes."
            val ref = follow("/a.txt")
            assertTrue(transcripts.isAvailable(ref).first())
            val found = transcripts.get(ref) as TranscriptResult.Found
            assertEquals(TranscriptParagraph(1_000, "Ada", "Hello."), found.paragraphs.first())
            assertEquals(4, found.paragraphs.size)
            files.clear()
            assertEquals(found, transcripts.get(ref))
            assertEquals(listOf("/a.txt"), asked)
        }

    @Test
    fun `when the feed names another file, that one is read`() =
        runTest {
            files["/a.txt"] = "First."
            files["/b.txt"] = "Corrected."
            val ref = follow("/a.txt")
            transcripts.get(ref)
            files["/feed.xml"] = feed("/b.txt")
            library.refresh(ref.podcastId)
            val found = transcripts.get(ref) as TranscriptResult.Found
            assertEquals(listOf("Corrected."), found.paragraphs.map { it.text })
        }

    @Test
    fun `a server that fails is asked again the next time, an empty file is none`() =
        runTest {
            val ref = follow("/a.txt")
            assertTrue(transcripts.get(ref) is TranscriptResult.Failed)
            files["/a.txt"] = "  "
            assertEquals(TranscriptResult.None, transcripts.get(ref))
        }

    @Test
    fun `an episode whose feed names none has none`() =
        runTest {
            val ref = follow()
            assertEquals(false, transcripts.isAvailable(ref).first())
            assertEquals(TranscriptResult.None, transcripts.get(ref))
            assertEquals(emptyList<String>(), asked)
        }

    @Test
    fun `unfollowing a show lets its transcripts go`() =
        runTest {
            files["/a.txt"] = "Hello."
            val ref = follow("/a.txt")
            transcripts.get(ref)
            library.unsubscribe(ref.podcastId)
            assertNull(db.transcripts().get(ref.podcastId, ref.guid))
        }

    @Test
    fun `the paragraph being said is the last that has started`() {
        val paragraphs = listOf(5_000L, 9_000L, 12_000L).map { TranscriptParagraph(it, null, "x") }
        assertNull(paragraphs.indexAt(4_999))
        assertEquals(0, paragraphs.indexAt(5_000))
        assertEquals(1, paragraphs.indexAt(11_999))
        assertEquals(2, paragraphs.indexAt(99_000))
        assertNull(listOf(TranscriptParagraph(null, null, "x")).indexAt(1))
    }
}
