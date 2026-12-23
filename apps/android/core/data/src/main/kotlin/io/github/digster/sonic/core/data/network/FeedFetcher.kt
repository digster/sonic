package io.github.digster.sonic.core.data.network

import io.github.digster.sonic.core.model.SecureAddress
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.concurrent.TimeUnit

/** What a fetch gave. */
sealed interface FetchResult {
    data class Fetched(
        val bytes: ByteArray,
        /** The URL the feed was finally read from, after redirects. */
        val finalUrl: String,
        /** True when every redirect on the way was permanent (301 or 308): the feed has moved. */
        val movedPermanently: Boolean,
        val etag: String?,
        val lastModified: String?,
    ) : FetchResult

    /** 304: unchanged since the last fetch. */
    data object NotModified : FetchResult
}

class FeedFetchException(
    message: String,
    cause: Throwable? = null,
) : IOException(message, cause)

/**
 * Downloads feeds. Conditional requests (ETag and Last-Modified) keep refreshes
 * cheap; downloads larger than [maxBytes] are abandoned (the largest surveyed
 * feed was 15 MB).
 */
class FeedFetcher(
    private val client: OkHttpClient = defaultClient(),
    private val maxBytes: Long = 64L * 1024 * 1024,
) {
    suspend fun fetch(
        url: String,
        etag: String? = null,
        lastModified: String? = null,
    ): FetchResult =
        withContext(Dispatchers.IO) {
            val request =
                Request
                    .Builder()
                    .url(SecureAddress.of(url))
                    .apply {
                        etag?.let { header("If-None-Match", it) }
                        lastModified?.let { header("If-Modified-Since", it) }
                    }.build()
            try {
                client.newCall(request).execute().use { response -> result(response) }
            } catch (error: IOException) {
                if (error is FeedFetchException) throw error
                throw FeedFetchException("could not fetch $url: ${error.message}", error)
            } catch (error: IllegalArgumentException) {
                throw FeedFetchException("not a URL: $url", error)
            }
        }

    /**
     * Fetches the top of a feed, up to its first item, as a feed of its own: it says
     * what the show is called, and a feed can be megabytes long.
     */
    suspend fun fetchHead(url: String): ByteArray =
        withContext(Dispatchers.IO) {
            try {
                client.newCall(Request.Builder().url(SecureAddress.of(url)).build()).execute().use { response ->
                    if (!response.isSuccessful) throw FeedFetchException("the server answered ${response.code}")
                    val out = ByteArrayOutputStream()
                    val input = response.body.byteStream()
                    val buffer = ByteArray(16 * 1024)
                    while (out.size() < MAX_HEAD) {
                        val read = input.read(buffer)
                        if (read < 0) return@use out.toByteArray()
                        out.write(buffer, 0, read)
                        FeedHead.cut(out.toByteArray())?.let { return@use it }
                    }
                    throw FeedFetchException("no episode in the first $MAX_HEAD bytes")
                }
            } catch (error: IOException) {
                if (error is FeedFetchException) throw error
                throw FeedFetchException("could not fetch $url: ${error.message}", error)
            } catch (error: IllegalArgumentException) {
                throw FeedFetchException("not a URL: $url", error)
            }
        }

    private fun result(response: Response): FetchResult {
        if (response.code == 304) return FetchResult.NotModified
        if (!response.isSuccessful) throw FeedFetchException("the server answered ${response.code}")
        val body = response.body
        if (body.contentLength() > maxBytes) throw FeedFetchException("the feed is larger than $maxBytes bytes")
        val out = ByteArrayOutputStream()
        body.byteStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                out.write(buffer, 0, read)
                if (out.size() > maxBytes) throw FeedFetchException("the feed is larger than $maxBytes bytes")
            }
        }
        val redirects = generateSequence(response.priorResponse) { it.priorResponse }.toList()
        return FetchResult.Fetched(
            bytes = out.toByteArray(),
            finalUrl = response.request.url.toString(),
            movedPermanently = redirects.isNotEmpty() && redirects.all { it.code == 301 || it.code == 308 },
            etag = response.header("ETag"),
            lastModified = response.header("Last-Modified"),
        )
    }

    companion object {
        /** Show notes of the show itself are never this long. */
        private const val MAX_HEAD = 512 * 1024

        /** A generic client name: requests say nothing about the person listening. */
        const val USER_AGENT = "Sonic/0.1 (podcast app; Android)"

        fun defaultClient(): OkHttpClient =
            OkHttpClient
                .Builder()
                .connectTimeout(20, TimeUnit.SECONDS)
                .readTimeout(60, TimeUnit.SECONDS)
                .addInterceptor { chain ->
                    chain.proceed(
                        chain
                            .request()
                            .newBuilder()
                            .header("User-Agent", USER_AGENT)
                            .build(),
                    )
                }.build()
    }
}
