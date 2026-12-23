package io.github.digster.sonic.core.model

/** What a filter asks about an episode. */
data class EpisodeFacts(
    val positionSec: Long? = null,
    val durationSec: Long? = null,
    val played: Boolean? = null,
    val downloaded: Boolean = false,
    val saved: Boolean = false,
)

/** What a list of episodes is narrowed to: an episode has to pass every part that is set. */
data class EpisodeFilter(
    val listened: Listened? = null,
    val downloaded: Boolean = false,
    val saved: Boolean = false,
    val length: Length? = null,
) {
    enum class Listened { UNPLAYED, IN_PROGRESS, PLAYED }

    /** Under half an hour, up to an hour, and longer. */
    enum class Length { SHORT, MEDIUM, LONG }

    /** Nothing is set: every episode passes. */
    val isEmpty: Boolean get() = this == NONE

    fun allows(facts: EpisodeFacts): Boolean =
        (listened == null || listened == listened(facts)) &&
            (!downloaded || facts.downloaded) &&
            (!saved || facts.saved) &&
            (length == null || length == length(facts.durationSec))

    companion object {
        val NONE = EpisodeFilter()

        private fun listened(facts: EpisodeFacts): Listened =
            when {
                facts.played == true -> Listened.PLAYED
                (facts.positionSec ?: 0) > 0 -> Listened.IN_PROGRESS
                else -> Listened.UNPLAYED
            }

        /** Null when the length is not known, which a feed also says with a zero. */
        private fun length(durationSec: Long?): Length? =
            when {
                durationSec == null || durationSec <= 0 -> null
                durationSec < 30 * 60 -> Length.SHORT
                durationSec <= 60 * 60 -> Length.MEDIUM
                else -> Length.LONG
            }
    }
}

/** An episode as search looks at it. */
class SearchableEpisode(
    val ref: EpisodeRef,
    val title: SearchText,
    val show: SearchText,
    /** When it was published, or first seen. */
    val listedAt: Long,
    val facts: EpisodeFacts,
)

/** Finds episodes among those of every show. The rule and its cases are shared with the Mac (fixtures/episode-search). */
object EpisodeSearch {
    /** The episodes that [terms] find and [filter] lets through, the best match first. */
    fun find(
        terms: SearchTerms,
        episodes: List<SearchableEpisode>,
        filter: EpisodeFilter = EpisodeFilter.NONE,
    ): List<SearchableEpisode> {
        val (byTitle, withShow) =
            episodes
                .filter { filter.allows(it.facts) && isFound(terms, it) }
                .partition { terms.matches(it.title) }
        return byTitle.sortedWith(NEWEST_FIRST) + withShow.sortedWith(NEWEST_FIRST)
    }

    /** A show's name alone finds the show, not everything it ever published. */
    private fun isFound(
        terms: SearchTerms,
        episode: SearchableEpisode,
    ): Boolean = terms.isEmpty || (terms.touches(episode.title) && terms.matches(episode.title, episode.show))

    private val NEWEST_FIRST =
        compareByDescending<SearchableEpisode> { it.listedAt }
            .thenBy { it.ref.podcastId }
            .thenBy(CodePointOrder) { it.ref.guid }
}

/** Finds moments: bookmarks by their notes, transcripts by what is said in them. Shared with the Mac as well. */
object MomentSearch {
    /** What a bookmark's note is searched as. */
    data class Note(
        val id: String,
        val text: String?,
        val madeAt: Long,
    )

    /** Where a transcript has every word. */
    data class Hit(
        /** The first paragraph that has them. */
        val paragraph: Int,
        /** How many have. */
        val count: Int,
    )

    /** Whether [terms] are enough to look for: a single letter is in every paragraph. */
    fun isWorthwhile(terms: SearchTerms): Boolean = terms.length >= 2

    /** The bookmarks whose notes have every word, the one made last first. */
    fun notes(
        terms: SearchTerms,
        notes: List<Note>,
    ): List<Note> {
        if (!isWorthwhile(terms)) return emptyList()
        return notes
            .filter { terms.matches(it.text) }
            .sortedWith(compareByDescending<Note> { it.madeAt }.thenBy { it.id })
    }

    /** Where the words are in a transcript of [paragraphs] (text and speaker), or null when none has them all. */
    fun transcript(
        terms: SearchTerms,
        paragraphs: List<SearchText>,
    ): Hit? {
        if (!isWorthwhile(terms)) return null
        val found = paragraphs.indices.filter { terms.matches(paragraphs[it]) }
        return found.firstOrNull()?.let { Hit(it, found.size) }
    }

    private const val WORDS_BEFORE = 6

    /** [text] from shortly before the first of the words in it, so that what was found is in sight. */
    fun excerpt(
        terms: SearchTerms,
        text: String,
    ): String {
        val words = text.collapseWhiteSpace().split(' ')
        val first = words.indexOfFirst { terms.touches(SearchText(it)) }
        return if (first <= WORDS_BEFORE) text else "… " + words.drop(first - WORDS_BEFORE).joinToString(" ")
    }
}

/** The searches made last. The rule and its cases are shared with the Mac (fixtures/episode-search). */
object RecentSearches {
    const val KEPT = 10

    /** [recent], latest first, once [searched] has been searched for. */
    fun adding(
        searched: String,
        recent: List<String>,
    ): List<String> {
        val reading = SearchTerms.reading(searched)
        if (reading.isEmpty()) return recent
        return (listOf(searched.trimWhiteSpace()) + recent.filter { SearchTerms.reading(it) != reading }).take(KEPT)
    }
}
