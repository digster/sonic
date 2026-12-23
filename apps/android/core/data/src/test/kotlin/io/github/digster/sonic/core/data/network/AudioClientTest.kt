package io.github.digster.sonic.core.data.network

import kotlinx.coroutines.test.runTest
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.IOException
import java.net.ConnectException

/** Audio is had over https, whatever the redirects say. The Mac's `AudioRouteTests` has the same cases. */
class AudioClientTest {
    private class Answer(
        val code: Int = 200,
        val location: String? = null,
        val error: IOException? = null,
    )

    private val asked = mutableListOf<String>()
    private val ranges = mutableListOf<String?>()

    /** A client for which only [web] answers. */
    private fun client(web: Map<String, Answer>): OkHttpClient {
        val network =
            Interceptor { chain ->
                val request = chain.request()
                asked += request.url.toString()
                ranges += request.header("Range")
                val answer = web.getValue(request.url.toString())
                answer.error?.let { throw it }
                Response
                    .Builder()
                    .request(request)
                    .protocol(Protocol.HTTP_1_1)
                    .code(answer.code)
                    .message("-")
                    .apply { answer.location?.let { header("Location", it) } }
                    .body("".toResponseBody())
                    .build()
            }
        return OkHttpClient
            .Builder()
            .addInterceptor(SecureSteps())
            .addInterceptor(network)
            .build()
    }

    /** What is asked for [url], where only [web] answers. */
    private fun get(
        url: String,
        web: Map<String, Answer>,
    ): Response {
        val request =
            Request
                .Builder()
                .url(url)
                .header("Range", "bytes=100-")
                .build()
        return client(web).newCall(request).execute()
    }

    @Test
    fun `a plain address is asked for over https, and that is all when it answers`() {
        assertEquals(200, get("http://a.example/1.mp3", mapOf("https://a.example/1.mp3" to Answer())).code)
        assertEquals(listOf("https://a.example/1.mp3"), asked)
    }

    @Test
    fun `what fails over https is never asked for without`() {
        for (code in listOf(403, 404, 503)) {
            assertEquals(code, get("http://a.example/1.mp3", mapOf("https://a.example/1.mp3" to Answer(code))).code)
        }
        val web = mapOf("https://a.example/1.mp3" to Answer(error = ConnectException("refused")))
        assertThrows(ConnectException::class.java) { get("http://a.example/1.mp3", web) }
        assertEquals(List(4) { "https://a.example/1.mp3" }, asked)
    }

    @Test
    fun `each redirect is asked for over https, as the BBC's needs`() {
        val web =
            mapOf(
                "https://bbc.example/p0.mp3" to Answer(302, "http://cdn.example/ak/p0.mp3"),
                "https://cdn.example/ak/p0.mp3" to Answer(302, "/v1/p0.mp3"),
                "https://cdn.example/v1/p0.mp3" to Answer(302, "http://cdn.example/media/p0.mp3"),
                "https://cdn.example/media/p0.mp3" to Answer(206),
            )
        assertEquals(206, get("http://bbc.example/p0.mp3", web).code)
        assertEquals(web.keys.toList(), asked)
        assertEquals("the range is asked for all the way", List(4) { "bytes=100-" }, ranges)
    }

    @Test
    fun `redirects in a circle end`() {
        val web = mapOf("https://a.example/1.mp3" to Answer(302, "https://a.example/1.mp3"))
        assertThrows(IOException::class.java) { get("https://a.example/1.mp3", web) }
    }

    @Test
    fun `a speaker is given the end of a plain address's way, and any other as it is`() =
        runTest {
            val web =
                mapOf(
                    "https://bbc.example/p0.mp3" to Answer(302, "http://cdn.example/p0.mp3"),
                    "https://cdn.example/p0.mp3" to Answer(206),
                )
            assertEquals("https://cdn.example/p0.mp3", AudioClient.forSpeaker("http://bbc.example/p0.mp3", client(web)))
            assertEquals(setOf<String?>("bytes=0-0"), ranges.toSet())
            asked.clear()
            assertEquals("https://a.example/1.mp3", AudioClient.forSpeaker("https://a.example/1.mp3", client(web)))
            assertEquals(emptyList<String>(), asked)

            // Nobody answers: the speaker may as well try, over https.
            val down = mapOf("https://a.example/1.mp3" to Answer(error = ConnectException("refused")))
            assertEquals("https://a.example/1.mp3", AudioClient.forSpeaker("http://a.example/1.mp3", client(down)))
        }
}
