package io.github.digster.sonic.core.directory

import io.github.digster.sonic.core.model.startsWithAsciiIgnoringCase
import io.github.digster.sonic.core.model.trimWhiteSpace
import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonSyntaxException
import io.github.digster.sonic.core.sync.json.JsonValue
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import java.math.BigInteger

/** A show a podcast directory knows, with the feed Sonic follows it by. */
data class DirectoryShow(
    /** The directory's id for the show (iTunes' `collectionId`). */
    val id: Long,
    /** The show's RSS feed: what following it uses. */
    val feedUrl: String,
    val title: String?,
    val author: String? = null,
    /** The largest artwork the directory offers. */
    val artworkUrl: String? = null,
    /** How many episodes the directory counts (it may lag the feed). */
    val episodeCount: Long? = null,
    val genre: String? = null,
)

/** A directory's answer could not be read; [kind] is `not-json` or `not-directory`. */
class DirectoryReadException(
    val kind: String,
) : Exception("the directory's answer could not be read ($kind)")

/**
 * Reads an iTunes Search API answer, from a search or a lookup, by the rules of
 * fixtures/directory/README.md ("The directory"). A port of
 * `discovery.read_directory` in tools/ and `DirectoryAnswer` on the Mac.
 */
object DirectoryAnswer {
    /** The largest integer every platform reads exactly from JSON (2^53 − 1). */
    const val MAX_ID: Long = (1L shl 53) - 1

    private val ARTWORK_KEYS = listOf("artworkUrl600", "artworkUrl100", "artworkUrl60", "artworkUrl30")

    /**
     * The shows in the answer, in its order. Results without a usable id or web
     * feed are left out, and so is a repeat of a kept show's id or feed.
     */
    fun read(bytes: ByteArray): List<DirectoryShow> {
        val value =
            try {
                StrictJsonParser.parse(bytes)
            } catch (_: JsonSyntaxException) {
                throw DirectoryReadException("not-json")
            }
        val answer = value as? JsonObject ?: throw DirectoryReadException("not-directory")
        val results =
            when (val raw = answer["results"]) {
                null -> emptyList()
                is JsonArray -> raw.items
                else -> throw DirectoryReadException("not-directory")
            }
        val shows = mutableListOf<DirectoryShow>()
        val seenIds = mutableSetOf<Long>()
        val seenFeeds = mutableSetOf<String>()
        for (raw in results) {
            val show = show(raw) ?: continue
            if (show.id in seenIds || show.feedUrl in seenFeeds) continue
            seenIds += show.id
            seenFeeds += show.feedUrl
            shows += show
        }
        return shows
    }

    /** One result as a show, or null when the rules leave it out. */
    private fun show(raw: JsonValue): DirectoryShow? {
        val result = raw as? JsonObject ?: return null
        if (result.string("kind") != "podcast") return null
        val id = whole(result["collectionId"], low = 1) ?: return null
        val feedUrl = text(result, "feedUrl")?.takeIf(::hasWebScheme) ?: return null
        return DirectoryShow(
            id = id,
            feedUrl = feedUrl,
            title = text(result, "collectionName") ?: text(result, "trackName"),
            author = text(result, "artistName"),
            artworkUrl = ARTWORK_KEYS.firstNotNullOfOrNull { key -> text(result, key)?.takeIf(::hasWebScheme) },
            episodeCount = whole(result["trackCount"], low = 0),
            genre = text(result, "primaryGenreName"),
        )
    }

    /** A string field, trimmed; missing, empty or of another type gives null. */
    private fun text(
        result: JsonObject,
        key: String,
    ): String? = result.string(key)?.trimWhiteSpace()?.ifEmpty { null }

    /** An integer literal (no fraction, no exponent) from [low] to 2^53 − 1. */
    private fun whole(
        value: JsonValue?,
        low: Long,
    ): Long? {
        val exact = (value as? JsonNumber)?.takeIf { it.isIntegerLiteral }?.exactInteger ?: return null
        return exact.takeIf { it >= BigInteger.valueOf(low) && it <= BigInteger.valueOf(MAX_ID) }?.toLong()
    }

    /** Starts with `http://` or `https://` (ASCII letters in any case) and has more after it. */
    fun hasWebScheme(text: String): Boolean =
        listOf("http://", "https://").any { text.startsWithAsciiIgnoringCase(it) && text.length > it.length }
}
