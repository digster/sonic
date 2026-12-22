package io.github.digster.sonic.core.model

import java.time.Instant
import java.time.ZoneId

/** A bookmark as lists and the export need it. */
data class BookmarkSummary(
    val id: String,
    val episode: EpisodeRef,
    val positionSec: Long,
    val note: String?,
    /** When it was made, in milliseconds since 1970. */
    val madeAt: Long,
    val title: String?,
    val showTitle: String?,
    val publishedAt: Long?,
)

/** An episode's bookmarks, from its start to its end; never empty. */
data class BookmarkedEpisode(
    val episode: EpisodeRef,
    val bookmarks: List<BookmarkSummary>,
)

/**
 * Bookmarks by episode, and as Markdown. The rules and their cases are shared
 * with the Mac (fixtures/bookmarks).
 */
object BookmarkedEpisodes {
    /** The episodes of [bookmarks] (in any order), the one bookmarked last first. */
    fun of(bookmarks: List<BookmarkSummary>): List<BookmarkedEpisode> =
        bookmarks
            .groupBy { it.episode }
            .map { (episode, its) ->
                BookmarkedEpisode(
                    episode,
                    its.sortedWith(
                        compareBy<BookmarkSummary> { it.positionSec }.thenBy { it.madeAt }.thenBy { it.id },
                    ),
                )
            }.sortedWith(
                compareByDescending<BookmarkedEpisode> { group -> group.bookmarks.maxOf { it.madeAt } }
                    .thenBy { it.episode.podcastId }
                    .thenBy(CodePointOrder) { it.episode.guid },
            )

    /** [episodes] as a Markdown file, dates in [zone]. */
    fun markdown(
        episodes: List<BookmarkedEpisode>,
        zone: ZoneId,
    ): String =
        buildString {
            append("# Bookmarks\n")
            for (episode in episodes) {
                val details = episode.bookmarks.first()
                append("\n## ").append(plain(details.title) ?: "Untitled episode").append('\n')
                val published = details.publishedAt?.let { Instant.ofEpochMilli(it).atZone(zone).toLocalDate() }
                val line = listOfNotNull(plain(details.showTitle), published).joinToString(" · ")
                if (line.isNotEmpty()) append('\n').append(line).append('\n')
                append('\n')
                episode.bookmarks.forEach { append(item(it)).append('\n') }
            }
        }

    /** "12:34", "1:02:03": a moment in an episode. */
    fun moment(seconds: Long): String {
        val minutes = seconds / 60 % 60
        val rest = (seconds % 60).toString().padStart(2, '0')
        val hours = seconds / 3600
        return if (hours > 0) "$hours:${minutes.toString().padStart(2, '0')}:$rest" else "$minutes:$rest"
    }

    private fun item(bookmark: BookmarkSummary): String {
        val moment = "- **${moment(bookmark.positionSec)}**"
        val note = bookmark.note ?: return moment
        val lines = note.replace("\r\n", "\n").replace('\r', '\n').split('\n')
        return moment + " " + lines.joinToString("\n") { if (it.isEmpty()) it else "  $it" }.removePrefix("  ")
    }

    /** A title as text: Markdown's own signs escaped. Null when there is none. */
    private fun plain(title: String?): String? =
        title?.collapseWhiteSpace()?.takeIf { it.isNotEmpty() }?.replace(SIGNS) { "\\" + it.value }

    private val SIGNS = Regex("""[\\`*_\[\]<>#~]""")
}
