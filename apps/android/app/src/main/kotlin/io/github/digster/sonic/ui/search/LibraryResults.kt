package io.github.digster.sonic.ui.search

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyItemScope
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.BookmarkRow
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.search.LibraryFound
import io.github.digster.sonic.core.data.search.TranscriptMoment
import io.github.digster.sonic.core.directory.DirectoryShow
import io.github.digster.sonic.core.directory.SearchOutcome
import io.github.digster.sonic.core.model.BookmarkedEpisodes
import io.github.digster.sonic.core.model.EpisodeFilter
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.MomentSearch
import io.github.digster.sonic.core.model.SearchTerms
import io.github.digster.sonic.ui.components.Artwork
import io.github.digster.sonic.ui.components.ChipRow
import io.github.digster.sonic.ui.components.EpisodeFilterChips
import io.github.digster.sonic.ui.components.EpisodeRowItem
import io.github.digster.sonic.ui.components.rememberSearchedListState

/** How many of a kind are listed among everything; "See all" lists the rest. */
private const val SHOWS_AMONG_ALL = 3
private const val EPISODES_AMONG_ALL = 5
private const val MOMENTS_AMONG_ALL = 3

private val SearchScope.label: Int
    get() =
        when (this) {
            SearchScope.ALL -> R.string.search_scope_all
            SearchScope.SHOWS -> R.string.search_scope_shows
            SearchScope.EPISODES -> R.string.search_scope_episodes
            SearchScope.MOMENTS -> R.string.search_scope_moments
        }

/** A bookmark or a place in a transcript, in one list. */
private sealed interface Moment {
    val key: String

    data class Marked(
        val bookmark: BookmarkRow,
    ) : Moment {
        override val key get() = "bookmark/${bookmark.id}"
    }

    data class Said(
        val moment: TranscriptMoment,
    ) : Moment {
        override val key get() = "transcript/${moment.ref.podcastId}/${moment.ref.guid}"
    }
}

/** What words find: the library's things of the chosen kind, then the directory's shows. */
@Composable
internal fun LibraryResults(
    place: SearchPlace,
    library: LibraryFound,
    state: SearchUiState,
    actions: SearchActions,
    nowPlaying: EpisodeRef?,
) {
    Column(Modifier.fillMaxSize()) {
        ChipRow {
            SearchScope.entries.forEach { choice ->
                FilterChip(
                    selected = choice == place.scope,
                    onClick = { actions.show(choice) },
                    label = { Text(stringResource(choice.label)) },
                )
            }
        }
        val showsShows = place.scope == SearchScope.ALL || place.scope == SearchScope.SHOWS
        val moments =
            remember(library) { library.bookmarks.map(Moment::Marked) + library.transcripts.map(Moment::Said) }
        val foundNothing = stringResource(R.string.search_no_results, place.text.trim())
        when {
            place.scope == SearchScope.EPISODES -> {
                EpisodeFilterChips(place.filter, actions::filter)
                when {
                    library.episodes.isNotEmpty() -> {
                        ResultList(place, library, moments, state, actions, nowPlaying)
                    }

                    place.filter.isEmpty -> {
                        Message(foundNothing)
                    }

                    else -> {
                        Message(stringResource(R.string.filter_none_match)) {
                            TextButton(onClick = { actions.filter(EpisodeFilter.NONE) }) {
                                Text(stringResource(R.string.filter_clear))
                            }
                        }
                    }
                }
            }

            place.scope == SearchScope.MOMENTS && moments.isEmpty() -> {
                Message(foundNothing, stringResource(R.string.search_no_moments))
            }

            // With nothing of the library's to show, how the directory is doing has the whole page.
            showsShows && (if (place.scope == SearchScope.ALL) library.isEmpty else library.shows.isEmpty()) -> {
                val phase = state.phase
                when {
                    phase is SearchPhase.Failed -> SearchFailed(phase.message, actions)
                    phase !is SearchPhase.Found -> Searching()
                    state.newShows().isEmpty() -> Message(foundNothing, stringResource(R.string.search_no_results_body))
                    else -> ResultList(place, library, moments, state, actions, nowPlaying)
                }
            }

            else -> {
                ResultList(place, library, moments, state, actions, nowPlaying)
            }
        }
    }
}

/** What the directory adds: not a show the library has, unless it was followed right here, where it says so. */
private fun SearchUiState.newShows(): List<DirectoryShow> {
    val outcome = (phase as? SearchPhase.Found)?.outcome as? SearchOutcome.Shows
    return outcome?.shows.orEmpty().filter {
        followed.podcastId(it.feedUrl) == null || followed.isFromSearch(it.feedUrl)
    }
}

@Composable
private fun ResultList(
    place: SearchPlace,
    library: LibraryFound,
    moments: List<Moment>,
    state: SearchUiState,
    actions: SearchActions,
    nowPlaying: EpisodeRef?,
) {
    val terms = remember(library.query.text) { SearchTerms.of(library.query.text) }
    val scope = place.scope
    val isAll = scope == SearchScope.ALL
    LazyColumn(Modifier.fillMaxSize(), rememberSearchedListState(terms)) {
        if (isAll || scope == SearchScope.SHOWS) {
            section(
                R.string.search_your_shows,
                library.shows,
                limit = SHOWS_AMONG_ALL.takeIf { isAll },
                onSeeAll = { actions.show(SearchScope.SHOWS) },
                key = { "show/${it.id}" },
            ) { ShowRow(it, onOpen = { actions.openShow(it.id) }) }
        }
        if (isAll || scope == SearchScope.EPISODES) {
            section(
                R.string.search_scope_episodes,
                library.episodes,
                limit = EPISODES_AMONG_ALL.takeIf { isAll },
                onSeeAll = { actions.show(SearchScope.EPISODES) },
                key = { "episode/${it.podcastId}/${it.guid}" },
            ) {
                EpisodeRowItem(
                    it,
                    playing = nowPlaying == EpisodeRef(it.podcastId, it.guid),
                    onOpen = actions::openEpisode,
                    onPlay = actions::playEpisode,
                    onMore = actions::moreOf,
                )
            }
        }
        if (isAll || scope == SearchScope.MOMENTS) {
            section(
                R.string.search_scope_moments,
                moments,
                limit = MOMENTS_AMONG_ALL.takeIf { isAll },
                onSeeAll = { actions.show(SearchScope.MOMENTS) },
                key = { it.key },
            ) { MomentRow(it, terms, actions) }
        }
        if (isAll || scope == SearchScope.SHOWS) directory(state, actions)
    }
}

/** A heading and what is under it, or nothing at all when there is nothing. A null [limit] lists everything. */
private fun <T> LazyListScope.section(
    title: Int,
    things: List<T>,
    limit: Int?,
    onSeeAll: () -> Unit,
    key: (T) -> String,
    row: @Composable LazyItemScope.(T) -> Unit,
) {
    if (things.isEmpty()) return
    item(key = "heading/$title") {
        SectionHeading(stringResource(title)) {
            if (limit != null && things.size > limit) {
                TextButton(onClick = onSeeAll) { Text(stringResource(R.string.search_see_all)) }
            }
        }
    }
    items(if (limit == null) things else things.take(limit), key = key, itemContent = row)
}

/** The directory's shows under the library's results, or how its search is doing. */
private fun LazyListScope.directory(
    state: SearchUiState,
    actions: SearchActions,
) {
    item(key = "heading/directory") { SectionHeading(stringResource(R.string.search_new_shows)) }
    val shows = state.newShows()
    items(shows, key = { "directory/${it.id}" }) { show ->
        DirectoryShowRow(
            show,
            followed = state.followed.podcastId(show.feedUrl) != null,
            following = show.feedUrl in state.following,
            onOpen = { actions.open(show) },
            onFollow = { actions.follow(show.feedUrl) },
        )
    }
    if (shows.isNotEmpty()) return
    item(key = "directory") {
        Row(
            Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp).heightIn(min = 48.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val phase = state.phase
            val text =
                when (phase) {
                    is SearchPhase.Failed -> phase.message
                    is SearchPhase.Found -> stringResource(R.string.search_no_new_shows)
                    else -> stringResource(R.string.search_searching)
                }
            if (phase !is SearchPhase.Failed && phase !is SearchPhase.Found) {
                CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            }
            Text(
                text,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.weight(1f),
            )
            if (phase is SearchPhase.Failed) {
                TextButton(onClick = actions::retry) { Text(stringResource(R.string.search_try_again)) }
            }
        }
    }
}

/** A section's name, with maybe something to do at its end. */
@Composable
internal fun SectionHeading(
    text: String,
    action: @Composable () -> Unit = {},
) {
    Row(
        Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp).heightIn(min = 48.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text,
            style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.weight(1f).semantics { heading() },
        )
        action()
    }
}

/** A followed show: artwork, name and author. */
@Composable
private fun ShowRow(
    show: PodcastEntity,
    onOpen: () -> Unit,
) = ResultRow(show.imageUrl, onOpen) {
    Text(
        show.title ?: show.feedUrl,
        style = MaterialTheme.typography.titleSmall,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
    )
    show.author?.let { Details(it) }
}

/** Which episode, where in it, and the words around what was searched for. */
@Composable
private fun MomentRow(
    moment: Moment,
    terms: SearchTerms,
    actions: SearchActions,
) {
    when (moment) {
        is Moment.Marked -> {
            val bookmark = moment.bookmark
            MomentRow(
                bookmark.imageUrl,
                bookmark.title ?: bookmark.guid,
                stringResource(R.string.moment_bookmark, BookmarkedEpisodes.moment(bookmark.positionSec)),
                MomentSearch.excerpt(terms, bookmark.note.orEmpty()),
            ) { actions.play(bookmark) }
        }

        is Moment.Said -> {
            val found = moment.moment
            val start = found.paragraph.startMs
            val where =
                listOfNotNull(
                    if (start == null) {
                        stringResource(R.string.moment_transcript)
                    } else {
                        stringResource(R.string.moment_transcript_at, BookmarkedEpisodes.moment(start / 1000))
                    },
                    found.count.takeIf { it > 1 }?.let { pluralStringResource(R.plurals.moment_places, it, it) },
                )
            MomentRow(
                found.imageUrl,
                found.title ?: found.ref.guid,
                where.joinToString(" · "),
                MomentSearch.excerpt(terms, found.paragraph.text),
            ) { actions.open(found) }
        }
    }
}

@Composable
private fun MomentRow(
    imageUrl: String?,
    title: String,
    where: String,
    text: String,
    onClick: () -> Unit,
) = ResultRow(imageUrl, onClick) {
    Text(title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
    Text(where, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
    Text(text, style = MaterialTheme.typography.bodyMedium, maxLines = 3, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun Details(text: String) =
    Text(
        text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
    )

@Composable
private fun ResultRow(
    imageUrl: String?,
    onClick: () -> Unit,
    text: @Composable () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box { Artwork(imageUrl, size = 48.dp) }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) { text() }
    }
}
