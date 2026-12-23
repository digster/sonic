package io.github.digster.sonic.ui.search

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.digster.sonic.core.data.search.LibraryFound
import io.github.digster.sonic.core.data.search.LibraryQuery
import io.github.digster.sonic.core.data.search.LibrarySearch
import io.github.digster.sonic.core.directory.DirectoryException
import io.github.digster.sonic.core.directory.SearchInput
import io.github.digster.sonic.core.directory.SearchOutcome
import io.github.digster.sonic.core.model.EpisodeFilter
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.search.FollowedShows
import io.github.digster.sonic.search.ShowSearch
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.transformLatest
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** What the results area shows. */
sealed interface SearchPhase {
    /** The field is empty. */
    data object Idle : SearchPhase

    /** The first answer for the field is on its way. */
    data object Searching : SearchPhase

    /** The latest answer. */
    data class Found(
        val outcome: SearchOutcome,
    ) : SearchPhase

    /** The latest search failed; [message] says why and what to do. */
    data class Failed(
        val message: String,
    ) : SearchPhase
}

/** The Search tab's state. */
data class SearchUiState(
    /** Where the directory's search stands; the library answers by itself, and at once. */
    val phase: SearchPhase = SearchPhase.Idle,
    /** What the library has; null until it has been read, and for a link, which is not looked for in it. */
    val library: LibraryFound? = null,
    /** The searches made last, offered while the field is empty. */
    val recent: List<String> = emptyList(),
    /** A newer answer is on its way while an older one is shown. */
    val refreshing: Boolean = false,
    val followed: FollowedShows = FollowedShows(emptyList()),
    /** Found shows being followed right now, by feed address. */
    val following: Set<String> = emptySet(),
)

/**
 * The Search tab: looks through the library with every keystroke, and searches the
 * directory for the field's text once typing settles ([debounceMillis]),
 * or at once on the keyboard's search key. `transformLatest` cancels a search
 * when the text changes again, so an answer a newer search has overtaken is never
 * shown. The text itself is kept by the shell, above the tab, so it survives
 * switching tabs; the view model hears of each change through [query].
 */
@OptIn(ExperimentalCoroutinesApi::class)
class SearchViewModel(
    private val search: ShowSearch,
    /** The text the field holds as the tab opens: searched for at once. */
    initialText: String = "",
    private val debounceMillis: Long = 350,
    library: (Flow<LibraryQuery>) -> Flow<LibraryFound> = LibrarySearch.NONE,
    recent: Flow<List<String>> = flowOf(emptyList()),
    initialFilter: EpisodeFilter = EpisodeFilter.NONE,
) : ViewModel() {
    private data class Request(
        val text: String,
        val immediate: Boolean,
        /** Bumped by Try again, so the same text searches again. */
        val attempt: Int = 0,
    )

    private val requests = MutableStateFlow(Request(initialText, immediate = true))
    private val results = MutableStateFlow<Pair<SearchPhase, Boolean>>(SearchPhase.Idle to false)

    private val filter = MutableStateFlow(initialFilter)

    /** The library is searched for words; a pasted link means one show, which the directory finds. */
    private val query =
        combine(requests, filter) { request, filter ->
            LibraryQuery(if (SearchInput.classify(request.text) is SearchInput.Terms) request.text else "", filter)
        }.distinctUntilChanged()

    private val found =
        library(
            query,
        ).map { it.takeUnless { found -> found.query.text.isBlank() } }.onStart { emit(null) }

    val state: StateFlow<SearchUiState> =
        combine(results, found, recent, search.followed, search.following) {
            (phase, refreshing),
            library,
            recent,
            followed,
            following,
            ->
            SearchUiState(phase, library, recent, refreshing, followed, following)
        }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), SearchUiState())

    init {
        viewModelScope.launch {
            requests
                .transformLatest { request ->
                    val input = SearchInput.classify(request.text)
                    if (input == SearchInput.Empty) {
                        emit(SearchPhase.Idle to false)
                        return@transformLatest
                    }
                    // Keep the last answer on screen until the next arrives.
                    val shown = results.value.first
                    emit(if (shown is SearchPhase.Found) shown to true else SearchPhase.Searching to false)
                    if (!request.immediate) delay(debounceMillis)
                    val phase =
                        try {
                            SearchPhase.Found(search.find(input))
                        } catch (error: DirectoryException) {
                            LogCategory.SEARCH.log.i("search failed: %s", error.message)
                            SearchPhase.Failed(error.message ?: "Search failed.")
                        }
                    emit(phase to false)
                }.collect { results.value = it }
        }
    }

    /** The field's text changed (typing, pasting, or the tab opening with saved text). */
    fun query(text: String) {
        if (text == requests.value.text) return
        requests.value = Request(text, immediate = false)
    }

    /** Narrows the episodes that are found in the library. */
    fun filter(filter: EpisodeFilter) {
        this.filter.value = filter
    }

    /** The keyboard's search key: search now. */
    fun submit() {
        requests.update { it.copy(immediate = true, attempt = it.attempt + 1) }
    }

    /** Searches again after a failure. */
    fun retry() = submit()

    /** Follows a found show, staying on the results. */
    fun follow(feedUrl: String) = search.follow(feedUrl)
}
