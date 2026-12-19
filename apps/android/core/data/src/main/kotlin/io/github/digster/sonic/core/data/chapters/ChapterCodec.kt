package io.github.digster.sonic.core.data.chapters

import io.github.digster.sonic.core.model.Chapter
import io.github.digster.sonic.core.model.Chapters
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import kotlin.math.roundToLong

/**
 * Chapters to and from JSON: the publisher's podcast:chapters files, and
 * Sonic's own compact encoding for the cache.
 */
object ChapterCodec {
    private val WEB = listOf("https://", "http://")

    /**
     * A podcast:chapters file (github.com/Podcastindex-org/podcast-namespace,
     * "chapters.md"): `{"version": "1.2.0", "chapters": [{"startTime": 0,
     * "title": "…", "img": "…", "url": "…", "toc": true}]}`. Start times are
     * seconds and may have fractions. Chapters with `"toc": false` only change
     * the artwork and are left out of the list. Links and images are kept only
     * when they are web addresses. An unreadable file has no chapters.
     */
    fun parsePodcastChapters(text: String): List<Chapter> {
        val root =
            try {
                JSONObject(text.trimStart('\uFEFF'))
            } catch (_: JSONException) {
                return emptyList()
            }
        val items = root.optJSONArray("chapters") ?: return emptyList()
        val chapters =
            (0 until items.length()).mapNotNull { i ->
                val item = items.optJSONObject(i) ?: return@mapNotNull null
                if (!item.optBoolean("toc", true)) return@mapNotNull null
                val start = item.optDouble("startTime", Double.NaN)
                if (start.isNaN() || start.isInfinite()) return@mapNotNull null
                Chapter(
                    startMs = (start * 1000).roundToLong(),
                    title = item.text("title"),
                    url = item.text("url")?.takeIf(::isWeb),
                    imageUrl = item.text("img")?.takeIf(::isWeb),
                )
            }
        return Chapters.tidy(chapters)
    }

    /** Sonic's cache encoding: an array of `{"s": startMs, "t": title, "u": url, "i": image}`. */
    fun encode(chapters: List<Chapter>): String =
        JSONArray()
            .apply {
                chapters.forEach { chapter ->
                    put(
                        JSONObject()
                            .put("s", chapter.startMs)
                            .apply {
                                chapter.title?.let { put("t", it) }
                                chapter.url?.let { put("u", it) }
                                chapter.imageUrl?.let { put("i", it) }
                            },
                    )
                }
            }.toString()

    fun decode(json: String): List<Chapter> =
        try {
            val array = JSONArray(json)
            (0 until array.length()).map { i ->
                val item = array.getJSONObject(i)
                Chapter(item.getLong("s"), item.text("t"), item.text("u"), item.text("i"))
            }
        } catch (_: JSONException) {
            emptyList()
        }

    /** A string member, trimmed; null when missing, blank or not a string. */
    private fun JSONObject.text(name: String): String? = (opt(name) as? String)?.trim()?.takeIf { it.isNotEmpty() }

    private fun isWeb(url: String) = WEB.any { url.startsWith(it, ignoreCase = true) }
}
