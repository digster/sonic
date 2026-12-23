package io.github.digster.sonic.core.data.chapters

import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.db.ChapterSetEntity
import io.github.digster.sonic.core.data.db.ChapterSource
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.model.Chapter
import io.github.digster.sonic.core.model.Chapters
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.SecureAddress
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.runInterruptible
import okhttp3.OkHttpClient
import okhttp3.Request
import timber.log.Timber
import java.io.IOException
import java.util.concurrent.TimeUnit

/**
 * An episode's chapters (plan: "basic chapters"), from either source a
 * publisher uses: the podcast:chapters JSON file its feed names, or ID3 CHAP
 * frames inside the MP3, which the player reads and hands to [saveEmbedded].
 * The JSON file wins when both exist: it can carry links and artwork.
 *
 * Results are cached per episode, an empty result included, so a file is
 * fetched once; a failed or empty fetch is tried again after [RETRY_AFTER_MILLIS].
 */
class ChaptersRepository(
    private val db: SonicDatabase,
    private val client: OkHttpClient = FeedFetcher.defaultClient(),
    private val clock: Clock = Clock.SYSTEM,
) {
    private val log get() = Timber.tag("sonic.player")

    /** The episode's chapters as they become known; empty when it has none (or none yet). */
    fun observe(ref: EpisodeRef): Flow<List<Chapter>> =
        db.chapters().observe(ref.podcastId, ref.guid).map { set ->
            if (set == null || set.source == ChapterSource.NONE) emptyList() else ChapterCodec.decode(set.chaptersJson)
        }

    suspend fun get(ref: EpisodeRef): List<Chapter> =
        db
            .chapters()
            .get(ref.podcastId, ref.guid)
            ?.let { ChapterCodec.decode(it.chaptersJson) }
            .orEmpty()

    /**
     * Fetches the episode's chapters file when the feed names one and it has
     * not been read yet (or the last try found nothing, long enough ago).
     * Safe to call whenever the episode is shown or played.
     */
    suspend fun ensure(ref: EpisodeRef) {
        val existing = db.chapters().get(ref.podcastId, ref.guid)
        if (existing?.source == ChapterSource.JSON) return
        if (existing?.source == ChapterSource.NONE &&
            clock.nowMillis() - existing.fetchedAt < RETRY_AFTER_MILLIS
        ) {
            return
        }
        val url = db.episodes().get(ref.podcastId, ref.guid)?.chaptersUrl ?: return
        if (!url.startsWith("https://", ignoreCase = true) && !url.startsWith("http://", ignoreCase = true)) return
        val chapters =
            try {
                ChapterCodec.parsePodcastChapters(fetch(url))
            } catch (error: IOException) {
                log.w("chapters for %s could not be fetched: %s", ref.guid, error.message)
                emptyList()
            }
        when {
            chapters.isNotEmpty() -> store(ref, ChapterSource.JSON, chapters)

            // Keep what the audio file had; otherwise remember that there was nothing.
            existing?.source == ChapterSource.EMBEDDED -> Unit

            else -> store(ref, ChapterSource.NONE, emptyList())
        }
        log.d("chapters for %s: %d from %s", ref.guid, chapters.size, url)
    }

    /** Chapters the player found inside the audio file; kept unless the JSON file already gave some. */
    suspend fun saveEmbedded(
        ref: EpisodeRef,
        chapters: List<Chapter>,
    ) {
        if (chapters.isEmpty()) return
        val existing = db.chapters().get(ref.podcastId, ref.guid)
        if (existing?.source == ChapterSource.JSON) return
        val tidy = Chapters.tidy(chapters)
        if (existing?.source == ChapterSource.EMBEDDED && ChapterCodec.decode(existing.chaptersJson) == tidy) return
        store(ref, ChapterSource.EMBEDDED, tidy)
        log.d("chapters for %s: %d from the audio file", ref.guid, tidy.size)
    }

    private suspend fun store(
        ref: EpisodeRef,
        source: ChapterSource,
        chapters: List<Chapter>,
    ) = db.chapters().upsert(
        ChapterSetEntity(ref.podcastId, ref.guid, source, ChapterCodec.encode(chapters), clock.nowMillis()),
    )

    /** The chapters file's text; files over [MAX_BYTES] are refused (real ones are a few kilobytes). */
    private suspend fun fetch(url: String): String =
        runInterruptible(Dispatchers.IO) {
            client.newCall(Request.Builder().url(SecureAddress.of(url)).build()).execute().use { response ->
                if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
                val body = response.body
                if (body.contentLength() > MAX_BYTES) throw IOException("the chapters file is too large")
                val bytes = body.source().apply { request(MAX_BYTES + 1) }.buffer
                if (bytes.size > MAX_BYTES) throw IOException("the chapters file is too large")
                bytes.readUtf8()
            }
        }

    companion object {
        const val MAX_BYTES = 1024L * 1024
        val RETRY_AFTER_MILLIS = TimeUnit.DAYS.toMillis(1)
    }
}
