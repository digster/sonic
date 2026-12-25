package io.github.digster.sonic.settings

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.doublePreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStoreFile
import io.github.digster.sonic.core.data.ShowSettings
import io.github.digster.sonic.core.data.download.AutoDownload
import io.github.digster.sonic.core.model.LibraryOrder
import io.github.digster.sonic.core.model.LibrarySort
import io.github.digster.sonic.core.model.RecentSearches
import io.github.digster.sonic.core.playback.SoundSettings
import io.github.digster.sonic.ui.theme.Look
import io.github.digster.sonic.ui.theme.ThemeChoice
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import org.json.JSONArray

/**
 * This device's settings. They stay on the device: downloads depend on its
 * storage and its networks, and each device checks for new episodes and
 * notifies on its own. (Per-show choices, such as a show's own auto-download
 * and notifications, sync with the subscription instead.)
 */
data class Settings(
    /** Downloads wait for Wi-Fi, or another network that does not charge by the byte. */
    val wifiOnly: Boolean = true,
    /** What a refresh downloads for shows that have no choice of their own. Off until asked for. */
    val autoDownload: AutoDownload = AutoDownload.OFF,
    /** Deletes a download once its episode is played. */
    val removeAfterPlaying: Boolean = true,
    /**
     * Minutes between background checks for new episodes (the plan: every 5 hours
     * by default, as often as every 15 minutes, or never); 0 checks only on
     * demand and on opening the app.
     */
    val refreshIntervalMinutes: Int = 300,
    /** Notifies about new episodes of shows that have no choice of their own. */
    val notifyNewEpisodes: Boolean = true,
    /** How far skip back and skip forward jump (plan: "configurable skips"). */
    val skipBackSec: Int = 15,
    val skipForwardSec: Int = 30,
    /** The speed chosen last: for every show without one of its own. */
    val playbackSpeed: Double = 1.0,
    /** Shortens pauses, and evens out quiet and loud voices: for every show. */
    val sound: SoundSettings = SoundSettings(),
    /** Skips the ads that the Mac found, in every show. */
    val skipAds: Boolean = false,
    /** The theme, true black and compact lists. */
    val look: Look = Look(),
) {
    companion object {
        /** The skip lengths Settings offers, in seconds. */
        val SKIP_BACK_OPTIONS = listOf(5, 10, 15, 30, 45, 60)
        val SKIP_FORWARD_OPTIONS = listOf(10, 15, 30, 45, 60, 90)

        /** The intervals Settings offers, in minutes; 0 is "only when I refresh". WorkManager's floor is 15. */
        val REFRESH_INTERVALS = listOf(15, 30, 60, 120, 300, 720, 1440, 0)
    }
}

/** Where the Home card about background activity stands. */
data class BackgroundCardState(
    val dismissed: Boolean,
    val samsungStepDone: Boolean,
)

/** [Settings] in a Preferences DataStore. One instance per process: DataStore requires it. */
class SettingsRepository(
    private val store: DataStore<Preferences>,
) {
    val settings: Flow<Settings> =
        store.data.map { prefs ->
            Settings(
                wifiOnly = prefs[WIFI_ONLY] ?: Settings().wifiOnly,
                autoDownload = AutoDownload.of(prefs[AUTO_DOWNLOAD]) ?: Settings().autoDownload,
                removeAfterPlaying = prefs[REMOVE_AFTER_PLAYING] ?: Settings().removeAfterPlaying,
                refreshIntervalMinutes =
                    prefs[REFRESH_INTERVAL]?.takeIf { it in Settings.REFRESH_INTERVALS }
                        ?: Settings().refreshIntervalMinutes,
                notifyNewEpisodes = prefs[NOTIFY_NEW] ?: Settings().notifyNewEpisodes,
                skipBackSec = prefs[SKIP_BACK]?.takeIf { it in Settings.SKIP_BACK_OPTIONS } ?: Settings().skipBackSec,
                skipForwardSec =
                    prefs[SKIP_FORWARD]?.takeIf { it in Settings.SKIP_FORWARD_OPTIONS } ?: Settings().skipForwardSec,
                playbackSpeed = prefs[SPEED]?.let(ShowSettings::speedOnTenth) ?: Settings().playbackSpeed,
                sound =
                    SoundSettings(
                        trimSilence = prefs[TRIM_SILENCE] ?: false,
                        voiceBoost = prefs[VOICE_BOOST] ?: false,
                    ),
                skipAds = prefs[SKIP_ADS] ?: Settings().skipAds,
                look =
                    Look(
                        // One a newer version wrote is not known here: the default stands in.
                        theme = ThemeChoice.entries.find { it.name == prefs[THEME] } ?: Look().theme,
                        trueBlack = prefs[TRUE_BLACK] ?: false,
                        compactLists = prefs[COMPACT_LISTS] ?: false,
                    ),
            )
        }

    /** When every show was last checked, by any means; null before the first check. Shown in Settings. */
    val lastRefreshAt: Flow<Long?> = store.data.map { it[LAST_REFRESH] }

    /** Whether Sonic has asked for permission to notify, so it asks once and leaves it to Settings after. */
    val notificationPermissionAsked: Flow<Boolean> = store.data.map { it[PERMISSION_ASKED] ?: false }

    /** Whether the first-run steps are finished (or were skipped); until then the app opens on them. */
    val onboardingDone: Flow<Boolean> = store.data.map { it[ONBOARDING_DONE] ?: false }

    /** The Home card about background activity: dismissed, or its Samsung step opened. */
    val backgroundCard: Flow<BackgroundCardState> =
        store.data.map { BackgroundCardState(it[CARD_DISMISSED] ?: false, it[SAMSUNG_STEP_DONE] ?: false) }

    /** How Library sorts shows and playlists. */
    val librarySort: Flow<LibrarySort> =
        store.data
            .map { prefs ->
                // An order a newer version wrote is not known here: the default stands in.
                LibraryOrder.entries
                    .find { it.name == prefs[SORT_ORDER] }
                    ?.let { LibrarySort(it, prefs[SORT_REVERSED] ?: false) } ?: LibrarySort()
            }.distinctUntilChanged()

    /** The searches made last, latest first. */
    val recentSearches: Flow<List<String>> = store.data.map { recentSearches(it) }

    suspend fun current(): Settings = settings.first()

    /** Keeps [text] as the latest search (`RecentSearches`). */
    suspend fun addRecentSearch(text: String) {
        store.edit { it[RECENT_SEARCHES] = JSONArray(RecentSearches.adding(text, recentSearches(it))).toString() }
    }

    suspend fun removeRecentSearch(text: String) {
        store.edit { it[RECENT_SEARCHES] = JSONArray(recentSearches(it) - text).toString() }
    }

    suspend fun clearRecentSearches() {
        store.edit { it.remove(RECENT_SEARCHES) }
    }

    private fun recentSearches(from: Preferences): List<String> {
        val kept = JSONArray(from[RECENT_SEARCHES] ?: return emptyList())
        return List(kept.length(), kept::getString)
    }

    suspend fun setWifiOnly(value: Boolean) {
        store.edit { it[WIFI_ONLY] = value }
    }

    suspend fun setAutoDownload(value: AutoDownload) {
        store.edit { it[AUTO_DOWNLOAD] = value.value }
    }

    suspend fun setRemoveAfterPlaying(value: Boolean) {
        store.edit { it[REMOVE_AFTER_PLAYING] = value }
    }

    suspend fun setSkipBack(seconds: Int) {
        require(seconds in Settings.SKIP_BACK_OPTIONS) { "not an offered length: $seconds" }
        store.edit { it[SKIP_BACK] = seconds }
    }

    suspend fun setSkipForward(seconds: Int) {
        require(seconds in Settings.SKIP_FORWARD_OPTIONS) { "not an offered length: $seconds" }
        store.edit { it[SKIP_FORWARD] = seconds }
    }

    suspend fun setPlaybackSpeed(speed: Double) {
        store.edit { it[SPEED] = ShowSettings.speedOnTenth(speed) }
    }

    suspend fun setSound(sound: SoundSettings) {
        store.edit {
            it[TRIM_SILENCE] = sound.trimSilence
            it[VOICE_BOOST] = sound.voiceBoost
        }
    }

    suspend fun setSkipAds(value: Boolean) {
        store.edit { it[SKIP_ADS] = value }
    }

    suspend fun setLook(look: Look) {
        store.edit {
            it[THEME] = look.theme.name
            it[TRUE_BLACK] = look.trueBlack
            it[COMPACT_LISTS] = look.compactLists
        }
    }

    suspend fun setLibrarySort(sort: LibrarySort) {
        store.edit {
            it[SORT_ORDER] = sort.order.name
            it[SORT_REVERSED] = sort.reversed
        }
    }

    suspend fun setOnboardingDone() {
        store.edit { it[ONBOARDING_DONE] = true }
    }

    suspend fun dismissBackgroundCard() {
        store.edit { it[CARD_DISMISSED] = true }
    }

    /** Samsung's list cannot be read back, so opening it from Sonic counts as done. */
    suspend fun setSamsungStepDone() {
        store.edit { it[SAMSUNG_STEP_DONE] = true }
    }

    suspend fun setRefreshIntervalMinutes(value: Int) {
        require(value in Settings.REFRESH_INTERVALS) { "not an offered interval: $value" }
        store.edit { it[REFRESH_INTERVAL] = value }
    }

    suspend fun setNotifyNewEpisodes(value: Boolean) {
        store.edit { it[NOTIFY_NEW] = value }
    }

    suspend fun setLastRefreshAt(millis: Long) {
        store.edit { it[LAST_REFRESH] = millis }
    }

    suspend fun setNotificationPermissionAsked() {
        store.edit { it[PERMISSION_ASKED] = true }
    }

    companion object {
        private val THEME = stringPreferencesKey("look.theme")
        private val TRUE_BLACK = booleanPreferencesKey("look.trueBlack")
        private val COMPACT_LISTS = booleanPreferencesKey("look.compactLists")
        private val SORT_ORDER = stringPreferencesKey("library.sort")
        private val SORT_REVERSED = booleanPreferencesKey("library.sortReversed")
        private val RECENT_SEARCHES = stringPreferencesKey("search.recent")
        private val REFRESH_INTERVAL = intPreferencesKey("refresh.intervalMinutes")
        private val SKIP_BACK = intPreferencesKey("playback.skipBackSec")
        private val SKIP_FORWARD = intPreferencesKey("playback.skipForwardSec")
        private val SPEED = doublePreferencesKey("playback.speed")
        private val TRIM_SILENCE = booleanPreferencesKey("playback.trimSilence")
        private val VOICE_BOOST = booleanPreferencesKey("playback.voiceBoost")
        private val SKIP_ADS = booleanPreferencesKey("playback.skipAds")
        private val CARD_DISMISSED = booleanPreferencesKey("battery.cardDismissed")
        private val ONBOARDING_DONE = booleanPreferencesKey("onboarding.done")
        private val SAMSUNG_STEP_DONE = booleanPreferencesKey("battery.samsungStepDone")
        private val LAST_REFRESH = longPreferencesKey("refresh.lastAt")
        private val NOTIFY_NEW = booleanPreferencesKey("notifications.newEpisodes")
        private val PERMISSION_ASKED = booleanPreferencesKey("notifications.permissionAsked")
        private val WIFI_ONLY = booleanPreferencesKey("downloads.wifiOnly")
        private val AUTO_DOWNLOAD = stringPreferencesKey("downloads.autoDownload")
        private val REMOVE_AFTER_PLAYING = booleanPreferencesKey("downloads.removeAfterPlaying")

        fun create(context: Context): SettingsRepository =
            SettingsRepository(PreferenceDataStoreFactory.create { context.preferencesDataStoreFile("settings") })
    }
}
