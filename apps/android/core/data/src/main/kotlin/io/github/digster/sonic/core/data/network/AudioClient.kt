package io.github.digster.sonic.core.data.network

import io.github.digster.sonic.core.model.SecureAddress
import okhttp3.HttpUrl
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Response
import java.net.ProtocolException
import java.util.concurrent.TimeUnit

/** The network for episodes' audio, streamed and downloaded: over https at every step ([SecureSteps]). */
object AudioClient {
    fun create(
        connectTimeoutSec: Long = 20,
        readTimeoutSec: Long = 60,
    ): OkHttpClient =
        OkHttpClient
            .Builder()
            .connectTimeout(connectTimeoutSec, TimeUnit.SECONDS)
            .readTimeout(readTimeoutSec, TimeUnit.SECONDS)
            // SecureSteps follows them.
            .followRedirects(false)
            .followSslRedirects(false)
            .addInterceptor(SecureSteps())
            .build()
}

/**
 * Asks for a plain `http://` address over https, and for one that a redirect leads to
 * as well. The BBC's audio needs it: its hosts answer over https, and still redirect
 * to plain addresses, which Android refuses.
 */
internal class SecureSteps : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        var request = chain.request()
        repeat(MAX_STEPS) {
            val url = SecureAddress.of(request.url.toString())
            val response = chain.proceed(request.newBuilder().url(url).build())
            val next = response.redirect() ?: return response
            response.close()
            request = request.newBuilder().url(next).build()
        }
        throw ProtocolException("more than $MAX_STEPS redirects")
    }

    private fun Response.redirect(): HttpUrl? =
        if (code in REDIRECTS) header("Location")?.let(request.url::resolve) else null

    private companion object {
        const val MAX_STEPS = 20
        val REDIRECTS = setOf(301, 302, 303, 307, 308)
    }
}
