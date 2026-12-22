package io.github.digster.sonic.core.data.transcripts

import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.db.TranscriptEntity
import io.github.digster.sonic.core.data.network.FeedFetchException
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.data.network.FetchResult
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import timber.log.Timber

/** What asking for an episode's transcript came to. */
sealed interface TranscriptResult {
    data class Found(
        val paragraphs: List<TranscriptParagraph>,
    ) : TranscriptResult

    /** The feed names none, or nothing in it could be read. */
    data object None : TranscriptResult

    /** It could not be fetched; asking again may work. */
    data class Failed(
        val reason: String,
    ) : TranscriptResult
}

/**
 * Episodes' transcripts, from the files their feeds name. Each is fetched when it
 * is first opened, and kept, so it is there offline and in an instant after that.
 */
class TranscriptRepository(
    private val db: SonicDatabase,
    private val fetcher: FeedFetcher = FeedFetcher(maxBytes = MAX_BYTES),
) {
    private val log get() = Timber.tag("sonic.player")

    /** Whether the episode's feed names a transcript. */
    fun isAvailable(ref: EpisodeRef): Flow<Boolean> =
        db
            .episodes()
            .observe(ref.podcastId, ref.guid)
            .map { it?.transcriptUrl != null }
            .distinctUntilChanged()

    suspend fun get(ref: EpisodeRef): TranscriptResult {
        val url = db.episodes().get(ref.podcastId, ref.guid)?.transcriptUrl ?: return TranscriptResult.None
        val kept = db.transcripts().get(ref.podcastId, ref.guid)?.takeIf { it.url == url }
        kept?.let { TranscriptCodec.decode(it.paragraphsJson) }?.let { return TranscriptResult.Found(it) }
        val bytes =
            try {
                (fetcher.fetch(url) as? FetchResult.Fetched)?.bytes ?: return TranscriptResult.None
            } catch (error: FeedFetchException) {
                log.w("transcript of %s could not be fetched: %s", ref.guid, error.message)
                return TranscriptResult.Failed(error.message ?: "the server did not answer")
            }
        // A long one, word by word in JSON, would hold up the main thread.
        val paragraphs = withContext(Dispatchers.Default) { TranscriptReader.read(bytes.decodeToString()) }
        if (paragraphs == null) {
            log.w("nothing to read in the transcript of %s", ref.guid)
            return TranscriptResult.None
        }
        val json = TranscriptCodec.encode(paragraphs)
        // A row larger than Android's window onto the database could be written, and never read.
        if (json.length <= MAX_KEPT) db.transcripts().upsert(TranscriptEntity(ref.podcastId, ref.guid, url, json))
        log.d("transcript of %s: %d paragraphs", ref.guid, paragraphs.size)
        return TranscriptResult.Found(paragraphs)
    }

    companion object {
        /** An hour word by word, in JSON, is about a megabyte. */
        const val MAX_BYTES = 16L * 1024 * 1024
        private const val MAX_KEPT = 500_000
    }
}

/** Sonic's own encoding of a transcript for the cache: `[{"s": startMs, "w": speaker, "t": text}]`. */
internal object TranscriptCodec {
    fun encode(paragraphs: List<TranscriptParagraph>): String =
        JSONArray(
            paragraphs.map { paragraph ->
                JSONObject().put("t", paragraph.text).apply {
                    paragraph.startMs?.let { put("s", it) }
                    paragraph.speaker?.let { put("w", it) }
                }
            },
        ).toString()

    fun decode(json: String): List<TranscriptParagraph>? =
        try {
            val items = JSONArray(json)
            (0 until items.length()).map { index ->
                val item = items.getJSONObject(index)
                TranscriptParagraph(
                    startMs = if (item.has("s")) item.getLong("s") else null,
                    speaker = if (item.has("w")) item.getString("w") else null,
                    text = item.getString("t"),
                )
            }
        } catch (_: JSONException) {
            null
        }
}
