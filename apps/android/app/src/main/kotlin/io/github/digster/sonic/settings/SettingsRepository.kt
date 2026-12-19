package io.github.digster.sonic.settings

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStoreFile
import io.github.digster.sonic.core.data.download.AutoDownload
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map

/**
 * This device's settings. They stay on the device: downloads depend on its
 * storage and its networks. (Per-show choices, such as a show's own
 * auto-download, sync with the subscription instead.)
 */
data class Settings(
    /** Downloads wait for Wi-Fi, or another network that does not charge by the byte. */
    val wifiOnly: Boolean = true,
    /** What a refresh downloads for shows that have no choice of their own. Off until asked for. */
    val autoDownload: AutoDownload = AutoDownload.OFF,
    /** Deletes a download once its episode is played. */
    val removeAfterPlaying: Boolean = true,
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
            )
        }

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

    companion object {
        private val WIFI_ONLY = booleanPreferencesKey("downloads.wifiOnly")
        private val AUTO_DOWNLOAD = stringPreferencesKey("downloads.autoDownload")
        private val REMOVE_AFTER_PLAYING = booleanPreferencesKey("downloads.removeAfterPlaying")

        fun create(context: Context): SettingsRepository =
            SettingsRepository(PreferenceDataStoreFactory.create { context.preferencesDataStoreFile("settings") })
    }
}
