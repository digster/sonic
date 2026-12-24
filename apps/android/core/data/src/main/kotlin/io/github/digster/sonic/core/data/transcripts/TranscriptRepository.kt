package io.github.digster.sonic.core.data.transcripts

import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.db.TranscriptEntity
import io.github.digster.sonic.core.data.network.FeedFetchException
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.data.network.FetchResult
import io.github.digster.sonic.core.data.sync.DigestFiles
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import timber.log.Timber
import java.io.IOException

/** What asking for an episode's transcript came to. */
sealed interface TranscriptResult {
    data class Found(
        val paragraphs: List<TranscriptParagraph>,
        /** Sonic on the Mac wrote it down, which it does with mistakes. */
        val isMade: Boolean = false,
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
 * For an episode whose feed names none, there may be one that Sonic on the Mac made.
 */
class TranscriptRepository(
    private val db: SonicDatabase,
    private val fetcher: FeedFetcher = FeedFetcher(maxBytes = MAX_BYTES),
    /** Fetches a transcript that the Mac made, from Drive; null when it has none. Throws when it cannot. */
    private val fetchMade: suspend (EpisodeRef) -> List<TranscriptParagraph>? = { null },
) {
    private val log get() = Timber.tag("sonic.player")

    /** Whether the episode's feed names a transcript, or the Mac made one. */
    fun isAvailable(ref: EpisodeRef): Flow<Boolean> =
        combine(
            db.episodes().observe(ref.podcastId, ref.guid),
            db.digests().observe(ref.podcastId, ref.guid),
        ) { episode, digest -> episode?.transcriptUrl != null || digest?.hasTranscript == true }
            .distinctUntilChanged()

    suspend fun get(ref: EpisodeRef): TranscriptResult {
        val url = db.episodes().get(ref.podcastId, ref.guid)?.transcriptUrl ?: return made(ref)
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
        keep(ref, url, paragraphs)
        log.d("transcript of %s: %d paragraphs", ref.guid, paragraphs.size)
        return TranscriptResult.Found(paragraphs)
    }

    private suspend fun made(ref: EpisodeRef): TranscriptResult {
        if (db.digests().get(ref.podcastId, ref.guid)?.hasTranscript != true) return TranscriptResult.None
        val kept = db.transcripts().get(ref.podcastId, ref.guid)?.takeIf { it.url == DigestFiles.MADE }
        kept?.let { TranscriptCodec.decode(it.paragraphsJson) }?.let { return inTime(ref, it) }
        val paragraphs =
            try {
                fetchMade(ref)
            } catch (error: IOException) {
                log.w("transcript of %s could not be fetched from Drive: %s", ref.guid, error.message)
                return TranscriptResult.Failed("Google Drive did not give it")
            }
        if (paragraphs.isNullOrEmpty()) return TranscriptResult.None
        keep(ref, DigestFiles.MADE, paragraphs)
        return inTime(ref, paragraphs)
    }

    /** Without its times, when the audio played here is known to be another than the Mac's (fixtures/digests). */
    private suspend fun inTime(
        ref: EpisodeRef,
        paragraphs: List<TranscriptParagraph>,
    ): TranscriptResult {
        val digest =
            db
                .digests()
                .get(ref.podcastId, ref.guid)
                ?.let(DigestFiles::record)
                ?.let(DigestFiles::digest)
        val played = db.progress().get(ref.podcastId, ref.guid)?.durationSec
        val holds = played == null || digest == null || digest.fits(played * 1000)
        return TranscriptResult.Found(
            if (holds) paragraphs else paragraphs.map { it.copy(startMs = null) },
            isMade = true,
        )
    }

    private suspend fun keep(
        ref: EpisodeRef,
        url: String,
        paragraphs: List<TranscriptParagraph>,
    ) {
        val json = TranscriptCodec.encode(paragraphs)
        // A row larger than Android's window onto the database could be written, and never read.
        if (json.length <= MAX_KEPT) db.transcripts().upsert(TranscriptEntity(ref.podcastId, ref.guid, url, json))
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
