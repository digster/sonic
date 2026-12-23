package io.github.digster.sonic.core.data.download

import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.SocketEffect
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.io.IOException

/** The transfer itself, against a local HTTP server: whole files, resumes, and the ways it fails. */
class EpisodeDownloaderTest {
    @get:Rule
    val folder = TemporaryFolder()

    private lateinit var server: MockWebServer
    private val downloader = EpisodeDownloader()
    private val audio = ByteArray(10_000) { (it % 251).toByte() }

    @Before
    fun setUp() {
        server = MockWebServer().apply { start() }
    }

    @After
    fun tearDown() = server.close()

    private val target get() = File(folder.root, "episode.mp3")
    private val part get() = File(target.path + EpisodeDownloader.PART_SUFFIX)
    private val url get() = server.url("/e.mp3").toString()

    private fun audioResponse(
        bytes: ByteArray,
        code: Int = 200,
    ) = MockResponse
        .Builder()
        .code(code)
        .addHeader("Content-Type", "audio/mpeg")
        .body(okio.Buffer().write(bytes))

    private suspend fun failure(block: suspend () -> Unit): DownloadException =
        try {
            block()
            throw AssertionError("expected the download to fail")
        } catch (error: DownloadException) {
            error
        }

    @Test
    fun `a plain http address is asked for over https`() =
        runTest {
            val asked = mutableListOf<String>()
            val client =
                OkHttpClient
                    .Builder()
                    .addInterceptor { chain ->
                        asked += chain.request().url.toString()
                        throw IOException("not today")
                    }.build()
            failure { EpisodeDownloader(client).download("http://media.example.com/e.mp3", target) { _, _ -> } }
            assertEquals(listOf("https://media.example.com/e.mp3"), asked)
        }

    @Test
    fun `a whole file arrives in place, with progress, and nothing is left over`() =
        runTest {
            server.enqueue(audioResponse(audio).build())
            val reports = mutableListOf<Pair<Long, Long?>>()
            val size =
                downloader.download(url, target, progressEveryMillis = 0) { done, total ->
                    reports +=
                        done to total
                }
            assertEquals(audio.size.toLong(), size)
            assertArrayEquals(audio, target.readBytes())
            assertFalse(part.exists())
            assertEquals(audio.size.toLong() to audio.size.toLong(), reports.last())
            // Nothing about the listener is sent: a generic client name only.
            assertEquals(EpisodeDownloader.USER_AGENT, server.takeRequest().headers["User-Agent"])
        }

    @Test
    fun `a partial file is resumed from where it stopped`() =
        runTest {
            part.writeBytes(audio.copyOfRange(0, 4000))
            server.enqueue(
                audioResponse(audio.copyOfRange(4000, audio.size), code = 206)
                    .addHeader("Content-Range", "bytes 4000-9999/10000")
                    .build(),
            )
            downloader.download(url, target)
            assertEquals("bytes=4000-", server.takeRequest().headers["Range"])
            assertArrayEquals(audio, target.readBytes())
        }

    @Test
    fun `a server that ignores the range sends the whole file, which replaces the part`() =
        runTest {
            part.writeBytes(ByteArray(4000) { 7 })
            server.enqueue(audioResponse(audio).build())
            downloader.download(url, target)
            assertArrayEquals(audio, target.readBytes())
        }

    @Test
    fun `a resume at the wrong place, or a file that changed, starts again next time`() =
        runTest {
            part.writeBytes(audio.copyOfRange(0, 4000))
            server.enqueue(
                audioResponse(audio, code = 206).addHeader("Content-Range", "bytes 0-9999/10000").build(),
            )
            assertTrue(failure { downloader.download(url, target) }.retryable)
            assertFalse(part.exists())

            part.writeBytes(audio.copyOfRange(0, 4000))
            server.enqueue(MockResponse.Builder().code(416).build())
            assertTrue(failure { downloader.download(url, target) }.retryable)
            assertFalse(part.exists())
            assertFalse(target.exists())
        }

    @Test
    fun `a dropped connection keeps what arrived, to resume later`() =
        runTest {
            server.enqueue(audioResponse(audio).onResponseBody(SocketEffect.ShutdownConnection).build())
            val error = failure { downloader.download(url, target) }
            assertTrue(error.retryable)
            assertFalse(target.exists())
            assertTrue(part.length() in 1 until audio.size)
        }

    @Test
    fun `a web page in place of audio is refused`() =
        runTest {
            server.enqueue(
                MockResponse
                    .Builder()
                    .code(200)
                    .addHeader("Content-Type", "text/html; charset=utf-8")
                    .body("<html>Sign in to the café Wi-Fi</html>")
                    .build(),
            )
            failure { downloader.download(url, target) }
            assertFalse(target.exists())
        }

    @Test
    fun `missing files are not retried, busy servers are`() =
        runTest {
            server.enqueue(MockResponse.Builder().code(404).build())
            assertFalse(failure { downloader.download(url, target) }.retryable)
            server.enqueue(MockResponse.Builder().code(503).build())
            assertTrue(failure { downloader.download(url, target) }.retryable)
            server.enqueue(MockResponse.Builder().code(429).build())
            assertTrue(failure { downloader.download(url, target) }.retryable)
        }

    @Test
    fun `content ranges are read strictly`() {
        assertEquals(100L to 1000L, EpisodeDownloader.parseContentRange("bytes 100-199/1000"))
        assertEquals(100L to null, EpisodeDownloader.parseContentRange("bytes 100-199/*"))
        assertNull(EpisodeDownloader.parseContentRange("bytes */1000"))
        assertNull(EpisodeDownloader.parseContentRange(null))
    }
}
