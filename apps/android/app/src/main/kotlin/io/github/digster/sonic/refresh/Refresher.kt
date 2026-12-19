package io.github.digster.sonic.refresh

import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.NewEpisodes
import io.github.digster.sonic.core.data.RefreshResult
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.settings.SettingsRepository
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.sync.Mutex
import java.util.concurrent.TimeUnit

/**
 * Checks every show for new episodes, whatever asked for it: a pull on Home or
 * Library, opening the app, or the background job. One check runs at a time;
 * a second request while one runs is dropped, because the running one covers
 * it. Screens show [refreshing] whichever started it.
 *
 * After a check, the new episodes that are recent (see [FRESH_FOR_MILLIS]) go
 * to [afterRefresh] (automatic downloads) and, for a background check only, to
 * [notify]: the listener who pulled to refresh is looking at the list already.
 */
class Refresher(
    private val library: LibraryRepository,
    private val settings: SettingsRepository,
    private val afterRefresh: suspend (List<RefreshResult>) -> Unit,
    private val notify: (found: List<NewEpisodes>, notifyByDefault: Boolean) -> Unit,
    private val clock: Clock = Clock.SYSTEM,
    /**
     * Runs first, inside the check: Drive sync, so shows followed on another
     * device are checked too (plan: a refresh "syncs with Drive first").
     */
    private val beforeRefresh: suspend (Trigger) -> Unit = {},
) {
    /** Why a check runs. */
    enum class Trigger { ON_DEMAND, APP_OPEN, SCHEDULED }

    /** The application supplies the refresher to the background job (as it does for downloads). */
    interface Provider {
        val refresher: Refresher
    }

    private val log get() = LogCategory.FEED.log
    private val running = Mutex()
    private val _refreshing = MutableStateFlow(false)
    val refreshing: StateFlow<Boolean> = _refreshing.asStateFlow()

    /**
     * Checks every show. Returns the recent new episodes per show, or null when
     * another check was already running.
     */
    suspend fun refreshAll(trigger: Trigger): List<NewEpisodes>? {
        if (!running.tryLock()) {
            log.d("refresh (%s) skipped: one is running", trigger)
            return null
        }
        _refreshing.value = true
        try {
            beforeRefresh(trigger)
            val started = clock.nowMillis()
            val results = library.refreshAll()
            val found = library.newEpisodes(results, publishedSince = started - FRESH_FOR_MILLIS)
            afterRefresh(found.map { show -> RefreshResult(show.podcastId, show.episodes.map { it.guid }) })
            if (trigger == Trigger.SCHEDULED) notify(found, settings.current().notifyNewEpisodes)
            settings.setLastRefreshAt(started)
            log.i(
                "refresh (%s): %d shows, %d new episodes, %d failed",
                trigger,
                results.size,
                found.sumOf { it.episodes.size },
                results.count { it.error != null },
            )
            return found
        } finally {
            _refreshing.value = false
            running.unlock()
        }
    }

    /** On opening the app: checks unless the last check is younger than [maxAgeMillis]. */
    suspend fun refreshIfStale(maxAgeMillis: Long = STALE_AFTER_MILLIS): List<NewEpisodes>? {
        val last = settings.lastRefreshAt.first()
        if (last != null && clock.nowMillis() - last < maxAgeMillis) return null
        return refreshAll(Trigger.APP_OPEN)
    }

    companion object {
        /**
         * An episode first seen in a check counts as new (for notifications and
         * automatic downloads) only if published in the last week, or undated.
         * A publisher that re-keys its whole back catalogue would otherwise
         * look like dozens of new episodes.
         */
        val FRESH_FOR_MILLIS = TimeUnit.DAYS.toMillis(7)

        /** Opening the app checks again once the last check is this old. */
        val STALE_AFTER_MILLIS = TimeUnit.MINUTES.toMillis(30)
    }
}
