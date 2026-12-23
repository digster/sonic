package io.github.digster.sonic.core.data.network

import kotlinx.coroutines.test.runTest
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/** Which address a feed is asked for at. */
class FeedFetcherAddressTest {
    private val asked = mutableListOf<String>()
    private val fetcher =
        FeedFetcher(
            OkHttpClient
                .Builder()
                .addInterceptor { chain ->
                    asked += chain.request().url.toString()
                    Response
                        .Builder()
                        .request(chain.request())
                        .protocol(Protocol.HTTP_1_1)
                        .code(200)
                        .message("OK")
                        .body("<rss><channel><item/></channel></rss>".toResponseBody())
                        .build()
                }.build(),
        )

    @Test
    fun `a plain http address is asked for over https, and is not one that moved`() =
        runTest {
            val fetched = fetcher.fetch("http://feed.example.com/rss.xml") as FetchResult.Fetched
            assertFalse(fetched.movedPermanently)
            fetcher.fetchHead("http://feed.example.com/rss.xml")
            assertEquals(List(2) { "https://feed.example.com/rss.xml" }, asked)
        }
}
