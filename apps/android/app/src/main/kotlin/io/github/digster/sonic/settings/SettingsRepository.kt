package io.github.digster.sonic.settings

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStoreFile
import io.github.digster.sonic.core.data.download.AutoDownload
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map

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
    /** Hours between background checks for new episodes; 0 checks only on demand and on opening the app. */
    val refreshIntervalHours: Int = 3,
    /** Notifies about new episodes of shows that have no choice of their own. */
    val notifyNewEpisodes: Boolean = true,
) {
    companion object {
        /** The intervals Settings offers, in hours; 0 is "only when I refresh". */
        val REFRESH_INTERVALS = listOf(1, 3, 6, 12, 24, 0)
    }
}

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
                refreshIntervalHours =
                    prefs[REFRESH_INTERVAL]?.takeIf { it in Settings.REFRESH_INTERVALS }
                        ?: Settings().refreshIntervalHours,
                notifyNewEpisodes = prefs[NOTIFY_NEW] ?: Settings().notifyNewEpisodes,
            )
        }

    /** When every show was last checked, by any means; null before the first check. Shown in Settings. */
    val lastRefreshAt: Flow<Long?> = store.data.map { it[LAST_REFRESH] }

    /** Whether Sonic has asked for permission to notify, so it asks once and leaves it to Settings after. */
    val notificationPermissionAsked: Flow<Boolean> = store.data.map { it[PERMISSION_ASKED] ?: false }

    suspend fun current(): Settings = settings.first()

    suspend fun setWifiOnly(value: Boolean) {
        store.edit { it[WIFI_ONLY] = value }
    }

    suspend fun setAutoDownload(value: AutoDownload) {
        store.edit { it[AUTO_DOWNLOAD] = value.value }
    }

    suspend fun setRemoveAfterPlaying(value: Boolean) {
        store.edit { it[REMOVE_AFTER_PLAYING] = value }
    }

    suspend fun setRefreshIntervalHours(value: Int) {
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
        private val REFRESH_INTERVAL = intPreferencesKey("refresh.intervalHours")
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
