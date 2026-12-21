package io.github.digster.sonic.core.directory

import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import java.util.Locale
import java.util.logging.Logger
import kotlin.coroutines.cancellation.CancellationException

/** A podcast directory: finds shows by name, and looks one up by its id. */
interface PodcastDirectory {
    /** Shows matching [terms], best first. */
    suspend fun search(terms: String): List<DirectoryShow>

    /** The show with directory id [id], or null when it has none or no public feed. */
    suspend fun lookup(id: Long): DirectoryShow?
}

/**
 * Requests allowed in a sliding window: Apple asks iTunes Search API clients to
 * stay near 20 requests a minute. [reserve] says how long a request must wait
 * and records it at the moment it will be sent. Times are milliseconds from any
 * fixed start, so tests drive the window with whatever times they like.
 */
class RateWindow(
    private val limit: Int = 20,
    private val periodMillis: Long = 60_000,
) {
    private val sent = ArrayDeque<Long>()

    /** When the requests still inside the window were (or will be) sent, in order. */
    val reservations: List<Long> get() = sent.toList()

    /** Reserves the next request at or after [now]; returns how long to wait. */
    fun reserve(now: Long): Long {
        sent.removeAll { it <= now - periodMillis }
        // With `limit` requests in the window, the next may go once the oldest of the last `limit` leaves it.
        val at = if (sent.size < limit) now else maxOf(now, sent[sent.size - limit] + periodMillis)
        sent.addLast(at)
        return at - now
    }

    /** Gives back a reservation that was never used (its wait was cancelled). */
    fun release(at: Long) {
        val index = sent.lastIndexOf(at)
        if (index >= 0) sent.removeAt(index)
    }
}

/**
 * The iTunes Search API, which needs no key: search by name, lookup by id.
 * Answers are read by [DirectoryAnswer] (the shared rules), remembered for the
 * session (a few dozen, oldest forgotten first), and requests are spaced to
 * Apple's guidance by a [RateWindow].
 */
class ItunesDirectory(
    private val web: WebClient = OkHttpWebClient(),
    /** The storefront whose directory is asked (`US`, `CA`…): availability differs. */
    val country: String = storefront(),
    private val limit: Int = 25,
    private val window: RateWindow = RateWindow(),
    private val now: () -> Long = { System.nanoTime() / 1_000_000 },
    private val sleep: suspend (Long) -> Unit = { delay(it) },
) : PodcastDirectory {
    private val lock = Mutex()
    private val cache = LinkedHashMap<String, List<DirectoryShow>>()

    override suspend fun search(terms: String): List<DirectoryShow> {
        val url =
            SEARCH_URL
                .newBuilder()
                .addQueryParameter("media", "podcast")
                .addQueryParameter("entity", "podcast")
                .addQueryParameter("term", terms)
                .addQueryParameter("limit", limit.toString())
                .addQueryParameter("country", country)
                .build()
        return answer(url, key = "search:" + terms.lowercase(Locale.ROOT))
    }

    override suspend fun lookup(id: Long): DirectoryShow? {
        val url =
            LOOKUP_URL
                .newBuilder()
                .addQueryParameter("id", id.toString())
                .addQueryParameter("entity", "podcast")
                .addQueryParameter("country", country)
                .build()
        // A lookup by id answers with that show, or with nothing usable.
        return answer(url, key = "lookup:$id").firstOrNull { it.id == id }
    }

    /** The shows in the answer to [url], from the cache when it was asked before. */
    private suspend fun answer(
        url: HttpUrl,
        key: String,
    ): List<DirectoryShow> {
        lock.withLock { cache[key] }?.let { return it }
        waitForTurn()
        val response = web.get(url, mapOf("Accept" to "application/json"), MAX_BYTES)
        when (response.status) {
            in 200..299 -> {}

            // Apple answers a client over its limit with 403 (sometimes 429); 503 when it is down.
            403, 429, 503 -> {
                log.warning("the directory refused a request (${response.status})")
                throw DirectoryException.busy()
            }

            else -> {
                throw DirectoryException(DirectoryException.Kind.FAILED, "The directory answered ${response.status}.")
            }
        }
        val shows =
            try {
                DirectoryAnswer.read(response.body)
            } catch (error: DirectoryReadException) {
                log.severe("the directory's answer could not be read (${error.kind})")
                throw DirectoryException(
                    DirectoryException.Kind.UNREADABLE,
                    "The directory’s answer could not be read.",
                )
            }
        lock.withLock {
            cache[key] = shows
            while (cache.size > CACHE_SIZE) cache.remove(cache.keys.first())
        }
        return shows
    }

    /** Waits until the rate window lets another request go. */
    private suspend fun waitForTurn() {
        val at = now()
        val wait = lock.withLock { window.reserve(at) }
        if (wait <= 0) return
        log.fine("waiting ${wait}ms for the directory's rate limit")
        try {
            sleep(wait)
        } catch (cancelled: CancellationException) {
            // The person typed on: the request never went, so its place goes back.
            lock.withLock { window.release(at + wait) }
            throw cancelled
        }
    }

    companion object {
        private val SEARCH_URL = "https://itunes.apple.com/search".toHttpUrl()
        private val LOOKUP_URL = "https://itunes.apple.com/lookup".toHttpUrl()

        /** Answers are small (about 2 KB a show); anything far larger is not one. */
        private const val MAX_BYTES = 2 shl 20
        private const val CACHE_SIZE = 48
        private val log: Logger = Logger.getLogger("sonic.search")

        /** The storefront for [locale]: its two-letter region, or `US` when it has none. */
        fun storefront(locale: Locale = Locale.getDefault()): String =
            locale.country.takeIf { it.length == 2 && it.all { c -> c in 'A'..'Z' } } ?: "US"
    }
}
