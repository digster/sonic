package io.github.digster.sonic.sync

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.booleanPreferencesKey
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStoreFile
import io.github.digster.sonic.core.data.sync.SyncIssue
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** Why the last sync did not finish, in terms the owner can act on. */
enum class SyncProblem {
    /** Google access lapsed or was withdrawn: sign in again. */
    SIGN_IN,

    /** The Sonic folder was deleted or put in the bin: connect again. */
    FOLDER_GONE,

    /** The Drive API is turned off in the Google Cloud project. */
    API_OFF,

    /** The Drive is full. */
    DRIVE_FULL,

    /** Drive refused for another reason; the message says which. */
    REFUSED,

    /** No network, or Drive busy or down: tried again later. */
    OFFLINE,
}

/** What this device remembers about Drive sync between runs. */
data class SyncState(
    /** The Sonic folder's Drive id; null when Drive is not connected. */
    val folderId: String? = null,
    val account: String? = null,
    /** False until the first merge with the folder has finished: until then only the owner starts a sync. */
    val firstSyncDone: Boolean = false,
    val lastSyncAt: Long? = null,
    val problem: SyncProblem? = null,
    /** Drive's own words for [problem], for Settings. */
    val problemDetail: String? = null,
    val issues: List<SyncIssue> = emptyList(),
    /** Google's clock minus this device's, from the last sync. */
    val clockOffsetMillis: Long? = null,
    /** [io.github.digster.sonic.core.data.sync.SyncReport.fingerprint] of the last sync; null when it left a change. */
    val fingerprint: String? = null,
) {
    val connected: Boolean get() = folderId != null && firstSyncDone
}

/** [SyncState] in its own Preferences DataStore, apart from the owner's settings. */
class SyncStore(
    private val store: DataStore<Preferences>,
) {
    val state: Flow<SyncState> =
        store.data.map { prefs ->
            SyncState(
                folderId = prefs[FOLDER],
                account = prefs[ACCOUNT],
                firstSyncDone = prefs[FIRST_DONE] ?: false,
                lastSyncAt = prefs[LAST_SYNC],
                problem = prefs[PROBLEM]?.let { name -> SyncProblem.entries.firstOrNull { it.name == name } },
                problemDetail = prefs[PROBLEM_DETAIL],
                issues = prefs[ISSUES]?.let(::decodeIssues).orEmpty(),
                clockOffsetMillis = prefs[CLOCK_OFFSET],
                fingerprint = prefs[FINGERPRINT],
            )
        }

    suspend fun current(): SyncState = state.first()

    /** Points sync at a folder; a different folder than before starts over with a first connect. */
    suspend fun connect(
        folderId: String,
        account: String?,
    ) = store.edit {
        if (it[FOLDER] != folderId) {
            it[FIRST_DONE] = false
            it.remove(FINGERPRINT)
            it.remove(LAST_SYNC)
        }
        it[FOLDER] = folderId
        account?.let { email -> it[ACCOUNT] = email } ?: it.remove(ACCOUNT)
        it.remove(PROBLEM)
        it.remove(PROBLEM_DETAIL)
        it.remove(ISSUES)
    }

    suspend fun synced(
        at: Long,
        issues: List<SyncIssue>,
        clockOffsetMillis: Long?,
        fingerprint: String?,
    ) = store.edit {
        it[FIRST_DONE] = true
        it[LAST_SYNC] = at
        it.remove(PROBLEM)
        it.remove(PROBLEM_DETAIL)
        if (issues.isEmpty()) it.remove(ISSUES) else it[ISSUES] = encodeIssues(issues)
        clockOffsetMillis?.let { offset -> it[CLOCK_OFFSET] = offset }
        if (fingerprint != null) it[FINGERPRINT] = fingerprint else it.remove(FINGERPRINT)
    }

    suspend fun failed(
        problem: SyncProblem,
        detail: String?,
    ) = store.edit {
        it[PROBLEM] = problem.name
        detail?.let { text -> it[PROBLEM_DETAIL] = text } ?: it.remove(PROBLEM_DETAIL)
    }

    /** Forgets the folder; the library stays on the device and in Drive. */
    suspend fun disconnect(problem: SyncProblem? = null) =
        store.edit {
            val offset = it[CLOCK_OFFSET]
            it.clear()
            offset?.let { value -> it[CLOCK_OFFSET] = value }
            problem?.let { p -> it[PROBLEM] = p.name }
        }

    companion object {
        private val FOLDER = stringPreferencesKey("drive.folderId")
        private val ACCOUNT = stringPreferencesKey("drive.account")
        private val FIRST_DONE = booleanPreferencesKey("drive.firstSyncDone")
        private val LAST_SYNC = longPreferencesKey("drive.lastSyncAt")
        private val PROBLEM = stringPreferencesKey("drive.problem")
        private val PROBLEM_DETAIL = stringPreferencesKey("drive.problemDetail")
        private val ISSUES = stringPreferencesKey("drive.issues")
        private val CLOCK_OFFSET = longPreferencesKey("drive.clockOffsetMillis")
        private val FINGERPRINT = stringPreferencesKey("drive.fingerprint")

        fun create(context: Context): SyncStore =
            SyncStore(PreferenceDataStoreFactory.create { context.preferencesDataStoreFile("sync") })

        internal fun encodeIssues(issues: List<SyncIssue>): String =
            JSONArray(
                issues.map { issue ->
                    JSONObject().apply {
                        put("file", issue.fileName)
                        when (issue) {
                            is SyncIssue.Newer -> {
                                put("type", "newer")
                            }

                            is SyncIssue.Unreadable -> {
                                put("type", "unreadable")
                                put("reason", issue.reason)
                            }

                            is SyncIssue.EmptyLibrary -> {
                                put("type", "emptyLibrary")
                                put("shows", issue.showsHere)
                            }

                            is SyncIssue.CannotWrite -> {
                                put("type", "cannotWrite")
                                put("reason", issue.reason)
                            }
                        }
                    }
                },
            ).toString()

        /** Issues as stored; any this version cannot read are dropped (the next sync finds them again). */
        internal fun decodeIssues(json: String): List<SyncIssue> =
            try {
                val array = JSONArray(json)
                (0 until array.length()).mapNotNull { index ->
                    val item = array.getJSONObject(index)
                    val file = item.optString("file")
                    when (item.optString("type")) {
                        "newer" -> SyncIssue.Newer(file)
                        "unreadable" -> SyncIssue.Unreadable(file, item.optString("reason"))
                        "emptyLibrary" -> SyncIssue.EmptyLibrary(item.optInt("shows"))
                        "cannotWrite" -> SyncIssue.CannotWrite(file, item.optString("reason"))
                        else -> null
                    }
                }
            } catch (_: JSONException) {
                emptyList()
            }
    }
}
