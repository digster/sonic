package io.github.digster.sonic.search

import io.github.digster.sonic.core.data.SubscribeResult
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.directory.SearchInput
import io.github.digster.sonic.core.directory.SearchOutcome
import io.github.digster.sonic.logging.LogCategory
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * Search's state that outlives the Search tab: which found shows are being
 * followed, and which were followed from search. Following runs in the app's
 * scope, so leaving the tab does not cancel it. One per process (AppContainer).
 */
class ShowSearch(
    private val finder: suspend (SearchInput) -> SearchOutcome,
    private val subscribe: suspend (String) -> SubscribeResult,
    private val podcasts: Flow<List<PodcastEntity>>,
    private val scope: CoroutineScope,
) {
    private val _following = MutableStateFlow<Set<String>>(emptySet())

    /** Found shows being followed right now, by feed address. */
    val following: StateFlow<Set<String>> = _following.asStateFlow()

    private val followedFeeds = MutableStateFlow<Map<String, String>>(emptyMap())

    private val _failures = MutableSharedFlow<String>(extraBufferCapacity = 4)

    /** Why following a found show failed, for the screen to show. */
    val failures: SharedFlow<String> = _failures.asSharedFlow()

    /** Which found shows are in the library; updates with every follow and unfollow. */
    val followed: Flow<FollowedShows> =
        combine(podcasts, followedFeeds) { library, fromSearch ->
            FollowedShows(library.map { it.feedUrl to it.id }, fromSearch)
        }

    /** What [input] leads to (the directory, Apple's lookup, Spotify's pages). */
    suspend fun find(input: SearchInput): SearchOutcome = finder(input)

    /** Follows a found show, staying where the screen is; does nothing if it is already being followed. */
    fun follow(feedUrl: String) {
        var started = false
        _following.update { current ->
            started = feedUrl !in current
            current + feedUrl
        }
        if (!started) return
        scope.launch {
            try {
                when (val result = subscribe(feedUrl)) {
                    is SubscribeResult.Subscribed -> {
                        followedFeeds.update { it + (feedUrl to result.podcastId) }
                    }

                    is SubscribeResult.AlreadyFollowed -> {
                        followedFeeds.update { it + (feedUrl to result.podcastId) }
                    }

                    is SubscribeResult.Failed -> {
                        LogCategory.SEARCH.log.w("could not follow %s: %s", feedUrl, result.reason)
                        _failures.emit(result.reason)
                    }
                }
            } finally {
                _following.update { it - feedUrl }
            }
        }
    }
}

/**
 * Which found shows are followed, by feed address: the library's own addresses,
 * and shows followed from search whose feed has moved since (the library keeps
 * the new address). A show followed from search and later unfollowed is not followed.
 */
class FollowedShows(
    library: List<Pair<String, String>>,
    private val fromSearch: Map<String, String> = emptyMap(),
) {
    private val byFeed = library.reversed().toMap() // the first of two shows on one address wins
    private val ids = library.map { it.second }.toSet()

    /** The followed show's id for a feed address, or null. */
    fun podcastId(feedUrl: String): String? = byFeed[feedUrl] ?: fromSearch[feedUrl]?.takeIf { it in ids }

    /** Whether the show was followed from these results, where it should stay with its new label. */
    fun isFromSearch(feedUrl: String): Boolean = feedUrl in fromSearch

    /** Whether the show with this id is in the library. */
    fun contains(podcastId: String): Boolean = podcastId in ids
}
