package io.github.digster.sonic.core.data.search

import io.github.digster.sonic.core.data.db.BookmarkRow
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.SearchableRow
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.db.TranscriptRow
import io.github.digster.sonic.core.data.transcripts.TranscriptCodec
import io.github.digster.sonic.core.data.transcripts.TranscriptParagraph
import io.github.digster.sonic.core.model.EpisodeFacts
import io.github.digster.sonic.core.model.EpisodeFilter
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.EpisodeSearch
import io.github.digster.sonic.core.model.MomentSearch
import io.github.digster.sonic.core.model.SearchTerms
import io.github.digster.sonic.core.model.SearchText
import io.github.digster.sonic.core.model.SearchableEpisode
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.conflate
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.flowOn
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart

/** What the library is searched for. */
data class LibraryQuery(
    val text: String = "",
    /** Narrows the episodes; shows and moments have nothing to filter by. */
    val filter: EpisodeFilter = EpisodeFilter.NONE,
)

/** Where a transcript has the words that were searched for. */
data class TranscriptMoment(
    val ref: EpisodeRef,
    val title: String?,
    val podcastTitle: String?,
    val imageUrl: String?,
    /** The first paragraph that has them all, and which one it is. */
    val paragraph: TranscriptParagraph,
    val index: Int,
    /** How many paragraphs have them. */
    val count: Int,
)

/** What a search finds in the library. */
data class LibraryFound(
    val query: LibraryQuery,
    val shows: List<PodcastEntity> = emptyList(),
    val episodes: List<EpisodeRow> = emptyList(),
    val bookmarks: List<BookmarkRow> = emptyList(),
    val transcripts: List<TranscriptMoment> = emptyList(),
) {
    val isEmpty: Boolean
        get() = shows.isEmpty() && episodes.isEmpty() && bookmarks.isEmpty() && transcripts.isEmpty()
}

/**
 * Searches everything the library holds: shows, the episodes of all of them, and
 * moments (bookmarks' notes, and the transcripts on the device). The rules are
 * `:core:model`'s; this keeps the text they look at, folded, so that a keystroke
 * reads no database. Make one per search page: what it keeps goes with it.
 */
class LibrarySearch(
    private val db: SonicDatabase,
    private val compute: CoroutineDispatcher = Dispatchers.Default,
) {
    /** What [queries] find, again whenever the library changes. Nothing is read until something is typed. */
    fun find(queries: Flow<LibraryQuery>): Flow<LibraryFound> =
        combine(queries, shows(), episodes(), db.bookmarks().observeRows(), transcripts()) {
            query,
            shows,
            episodes,
            bookmarks,
            transcripts,
            ->
            val terms = SearchTerms.of(query.text)
            if (terms.isEmpty) return@combine LibraryFound(query)
            LibraryFound(
                query,
                shows = shows.filter { terms.matches(it.text) }.map { it.podcast },
                episodes =
                    EpisodeSearch
                        .find(
                            terms,
                            episodes.searchable,
                            query.filter,
                        ).map { episodes.rows.getValue(it.ref) },
                bookmarks = bookmarks(terms, bookmarks),
                transcripts = transcripts.mapNotNull { it.find(terms) },
            )
        }.conflate().flowOn(compute)

    private class FoldedShow(
        val podcast: PodcastEntity,
    ) {
        val text = SearchText(podcast.title ?: podcast.feedUrl, podcast.author)
    }

    private fun shows(): Flow<List<FoldedShow>> = db.podcasts().observeAll().map { shows -> shows.map(::FoldedShow) }

    private class Episodes(
        val rows: Map<EpisodeRef, EpisodeRow>,
        val searchable: List<SearchableEpisode>,
    )

    /**
     * Playback saves its place every 15 seconds, and each time the rows come again:
     * their text is folded only when it is new.
     */
    private fun episodes(): Flow<Episodes> {
        var titles = emptyMap<String, SearchText>()
        return db.episodes().observeSearchable().map { rows ->
            val known = titles
            val folded = HashMap<String, SearchText>(rows.size)

            fun text(of: String?) = folded.getOrPut(of.orEmpty()) { known[of.orEmpty()] ?: SearchText(of) }
            val searchable = rows.map { row -> row.searchable(text(row.episode.title), text(row.episode.podcastTitle)) }
            titles = folded
            Episodes(rows.associate { EpisodeRef(it.episode.podcastId, it.episode.guid) to it.episode }, searchable)
        }
    }

    private fun SearchableRow.searchable(
        title: SearchText,
        show: SearchText,
    ) = SearchableEpisode(
        EpisodeRef(episode.podcastId, episode.guid),
        title,
        show,
        listedAt,
        EpisodeFacts(episode.positionSec, episode.durationSec, episode.played, downloaded, saved),
    )

    private fun bookmarks(
        terms: SearchTerms,
        rows: List<BookmarkRow>,
    ): List<BookmarkRow> {
        val byId = rows.associateBy { it.id }
        return MomentSearch
            .notes(terms, rows.map { MomentSearch.Note(it.id, it.note, it.madeAt) })
            .mapNotNull { byId[it.id] }
    }

    private class FoldedTranscript(
        val row: TranscriptRow,
        val paragraphs: List<TranscriptParagraph>,
    ) {
        private val text = paragraphs.map { SearchText(it.text, it.speaker) }

        fun find(terms: SearchTerms): TranscriptMoment? =
            MomentSearch.transcript(terms, text)?.let { (index, count) ->
                TranscriptMoment(
                    EpisodeRef(row.podcastId, row.guid),
                    row.title,
                    row.podcastTitle,
                    row.imageUrl,
                    paragraphs[index],
                    index,
                    count,
                )
            }
    }

    /** They are long and take a while to read, so the rest is found without them at first. */
    private fun transcripts(): Flow<List<FoldedTranscript>> {
        var known = emptyMap<TranscriptRow, FoldedTranscript>()
        return db
            .transcripts()
            .observeRows()
            .distinctUntilChanged()
            .map { rows ->
                val folded =
                    rows.mapNotNull { row ->
                        known[row] ?: TranscriptCodec.decode(row.paragraphsJson)?.let { FoldedTranscript(row, it) }
                    }
                known = folded.associateBy { it.row }
                folded
            }.onStart { emit(emptyList()) }
    }

    companion object {
        /** A search that has no library, for tests and previews of the page. */
        val NONE: (Flow<LibraryQuery>) -> Flow<LibraryFound> = { flowOf(LibraryFound(LibraryQuery())) }
    }
}
