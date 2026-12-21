package io.github.digster.sonic.core.directory

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.concurrent.TimeUnit

/** Why search could not get an answer; [message] is written to be shown. */
class DirectoryException(
    val kind: Kind,
    message: String,
) : IOException(message) {
    enum class Kind {
        /** No network (or no name lookup, which is how being offline shows). */
        OFFLINE,

        /** The service is refusing requests for now (rate limited or down). */
        BUSY,

        /** It answered, but not with something Sonic can read. */
        UNREADABLE,

        /** Anything else: a timeout, a refused connection, an unexpected status. */
        FAILED,
    }

    companion object {
        fun offline() = DirectoryException(Kind.OFFLINE, "You’re offline. Search needs the internet.")

        fun busy() = DirectoryException(Kind.BUSY, "The directory is busy. Try again in a minute.")
    }
}

/** An HTTP answer: its status and body. */
class WebResponse(
    val status: Int,
    val body: ByteArray,
)

/**
 * Fetches web pages and API answers for search. The directory and the Spotify
 * page reader take one of these, so tests hand them canned answers.
 */
fun interface WebClient {
    /** GETs [url]. Throws only when no HTTP answer arrived; any status is returned. */
    suspend fun get(
        url: HttpUrl,
        headers: Map<String, String>,
        maxBytes: Int,
    ): WebResponse
}

/** The app's [WebClient]: OkHttp with no cache and no cookies, whose user agent names only the app. */
class OkHttpWebClient(
    private val client: OkHttpClient = defaultClient(),
) : WebClient {
    override suspend fun get(
        url: HttpUrl,
        headers: Map<String, String>,
        maxBytes: Int,
    ): WebResponse =
        withContext(Dispatchers.IO) {
            val request =
                Request
                    .Builder()
                    .url(url)
                    .apply { headers.forEach { (name, value) -> header(name, value) } }
                    .build()
            try {
                client.newCall(request).execute().use { response ->
                    val out = ByteArrayOutputStream()
                    response.body.byteStream().use { input ->
                        val buffer = ByteArray(16 * 1024)
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            out.write(buffer, 0, read)
                            if (out.size() > maxBytes) {
                                throw DirectoryException(
                                    DirectoryException.Kind.UNREADABLE,
                                    "The answer was too large.",
                                )
                            }
                        }
                    }
                    WebResponse(response.code, out.toByteArray())
                }
            } catch (error: DirectoryException) {
                throw error
            } catch (error: IOException) {
                throw directoryException(error)
            }
        }

    companion object {
        /** Sonic's user agent: a generic client name, so requests say nothing about the listener. */
        const val USER_AGENT = "Sonic/0.1 (podcast app; Android)"

        /** Search is interactive: a slow answer should fail soon and say so. */
        fun defaultClient(): OkHttpClient =
            OkHttpClient
                .Builder()
                .connectTimeout(10, TimeUnit.SECONDS)
                .readTimeout(15, TimeUnit.SECONDS)
                .callTimeout(30, TimeUnit.SECONDS)
                .addInterceptor { chain ->
                    chain.proceed(
                        chain
                            .request()
                            .newBuilder()
                            .header("User-Agent", USER_AGENT)
                            .build(),
                    )
                }.build()

        /** What a failed connection means to the person searching. */
        fun directoryException(error: IOException): DirectoryException =
            when (error) {
                is UnknownHostException -> {
                    DirectoryException.offline()
                }

                is SocketTimeoutException -> {
                    DirectoryException(
                        DirectoryException.Kind.FAILED,
                        "The answer took too long. Try again.",
                    )
                }

                else -> {
                    DirectoryException(DirectoryException.Kind.FAILED, error.message ?: "The connection failed.")
                }
            }
    }
}
