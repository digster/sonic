package io.github.digster.sonic.sync

import android.app.PendingIntent
import android.content.Intent
import io.github.digster.sonic.core.data.sync.Approval
import io.github.digster.sonic.core.data.sync.CorrectedClock
import io.github.digster.sonic.core.data.sync.DriveSync
import io.github.digster.sonic.core.data.sync.LocalSyncData
import io.github.digster.sonic.core.data.sync.SyncCache
import io.github.digster.sonic.core.data.sync.SyncFolderGoneException
import io.github.digster.sonic.core.data.sync.SyncIssue
import io.github.digster.sonic.core.data.sync.SyncReport
import io.github.digster.sonic.core.data.transcripts.TranscriptParagraph
import io.github.digster.sonic.core.drive.DriveApi
import io.github.digster.sonic.core.drive.DriveException
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.sync.MergeMode
import io.github.digster.sonic.logging.LogCategory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.FlowPreview
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.debounce
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.IOException
import java.util.concurrent.TimeUnit

/** What the screens show about Drive sync. */
data class SyncStatus(
    val state: SyncState = SyncState(),
    /** Connecting or syncing now. */
    val busy: Boolean = false,
    /**
     * Connecting to a folder that already holds a library, from a device that
     * has one too, when the merge would add to either side: what it would add,
     * waiting for the owner to agree (plan, "What a device does when it first
     * connects"). When neither side would gain anything there is no question.
     */
    val firstMerge: SyncReport? = null,
    /** Why connecting failed, until the next attempt. */
    val connectError: String? = null,
) {
    /** A folder is chosen but the first merge has not run: the owner has to finish connecting. */
    val unfinished: Boolean get() = state.folderId != null && !state.firstSyncDone && firstMerge == null && !busy
}

/**
 * Drive sync for the app: connecting, every sync whatever asked for it, the
 * owner's answers to what sync cannot settle, and disconnecting.
 *
 * One run at a time. A sync asked for while one runs is dropped (the running
 * one covers it), or tried again later when a change asked for it; connecting and disconnecting wait their turn. Only the
 * owner starts the first merge with a folder; after that, sync runs when the
 * app opens, before every check for new episodes, and shortly after a change
 * (through [scheduleSync], which hands it to WorkManager so it waits for a
 * network and retries with back-off).
 *
 * Work runs in [scope], the app's own, so leaving a screen mid-connect does
 * not cancel it.
 */
class SyncCoordinator(
    private val engine: DriveSync,
    private val drive: DriveApi,
    private val access: DriveAccess,
    private val local: LocalSyncData,
    private val store: SyncStore,
    private val cache: SyncCache,
    private val clock: CorrectedClock,
    private val scope: CoroutineScope,
    /** Reads new and moved shows' feeds after a sync brought them. */
    private val refreshShows: suspend (List<String>) -> Unit,
    /** Stamps every followed show as changed now ("keep my shows"). */
    private val keepAllShows: suspend () -> Unit,
    /** Asks for a sync soon, when a network is there (the background job). */
    private val scheduleSync: () -> Unit,
) {
    /** What asked for a sync. */
    enum class Trigger { APP_OPEN, REFRESH, CHANGE, MANUAL }

    enum class Outcome { SYNCED, SKIPPED, NOT_CONNECTED, RETRY_LATER, FAILED }

    /** The application supplies the coordinator to the background job. */
    interface Provider {
        val sync: SyncCoordinator
    }

    private val log get() = LogCategory.SYNC.log
    private val running = Mutex()
    private val busy = MutableStateFlow(false)
    private val firstMerge = MutableStateFlow<SyncReport?>(null)
    private val connectError = MutableStateFlow<String?>(null)
    private val approvals = MutableStateFlow<Set<Approval>>(emptySet())
    private val finished =
        MutableSharedFlow<Unit>(extraBufferCapacity = 1, onBufferOverflow = BufferOverflow.DROP_OLDEST)

    /** Fires after every sync that finished: the player moves to places it brought. */
    val synced: Flow<Unit> = finished.asSharedFlow()

    val status: Flow<SyncStatus> =
        combine(store.state, busy, firstMerge, connectError) { state, busy, merge, error ->
            SyncStatus(state, busy, merge, error)
        }

    /** At process start: the clock correction from last time, and sync after local changes. */
    @OptIn(FlowPreview::class)
    fun start() {
        scope.launch { clock.setServerOffset(store.current().clockOffsetMillis) }
        scope.launch {
            // Playback saves its position every few seconds, so this also means
            // "shortly after playback pauses" (plan, "How sync works").
            local.changes().debounce(CHANGE_QUIET_MILLIS).collect {
                if (store.current().connected) scheduleSync()
            }
        }
    }

    /** An episode's transcript, which the Mac made, from Drive; null when it has none. */
    suspend fun madeTranscript(ref: EpisodeRef): List<TranscriptParagraph>? {
        val state = store.current()
        val folder = state.folderId?.takeIf { state.connected } ?: return null
        return engine.transcript(folder, ref)
    }

    /** One sync with the connected folder; does nothing when Drive is not connected. */
    suspend fun sync(trigger: Trigger): Outcome {
        val state = store.current()
        if (!state.connected) return Outcome.NOT_CONNECTED
        // A change that left nothing new for Drive (sync's own writes, a feed's bookkeeping) needs no request.
        if (trigger == Trigger.CHANGE && state.problem == null && state.fingerprint == local.fingerprint()) {
            return Outcome.SKIPPED
        }
        if (!running.tryLock()) {
            log.d("sync (%s) skipped: one is running", trigger)
            // The one running may have read this device's side before the change that asked
            // for this sync, so the background job comes back to look again.
            return if (trigger == Trigger.CHANGE) Outcome.RETRY_LATER else Outcome.SKIPPED
        }
        busy.value = true
        try {
            log.i("sync (%s)", trigger)
            return run(state.folderId!!, MergeMode.SYNC)
        } finally {
            busy.value = false
            running.unlock()
        }
    }

    /** Settings' "Sync now". */
    fun syncNow() {
        scope.launch { sync(Trigger.MANUAL) }
    }

    /**
     * Starts connecting Drive. Returns the screen to show when Google needs the
     * owner first (choosing an account, agreeing to the access); its answer
     * goes to [consentResult]. Otherwise connecting goes on in the background.
     *
     * Turning sync on and signing in again start with the choice of account:
     * Google still remembers the last one's consent and would reuse it unasked.
     * Finishing a connect that was cut short does not ask twice.
     */
    suspend fun connect(): PendingIntent? {
        connectError.value = null
        val state = store.current()
        val chooseAccount = state.folderId == null || state.problem == SyncProblem.SIGN_IN
        return when (val request = access.request(chooseAccount)) {
            AccessRequest.Granted -> {
                scope.launch { continueConnect() }
                null
            }

            is AccessRequest.NeedsConsent -> {
                request.intent
            }

            is AccessRequest.Failed -> {
                connectError.value = request.reason
                null
            }
        }
    }

    fun consentResult(data: Intent?) {
        when (val result = access.consentResult(data)) {
            AccessRequest.Granted -> scope.launch { continueConnect() }
            is AccessRequest.NeedsConsent -> connectError.value = "Google needs another step; try again."
            is AccessRequest.Failed -> connectError.value = result.reason
        }
    }

    /** The owner agreed to the first merge [SyncStatus.firstMerge] described. */
    fun confirmFirstMerge() {
        scope.launch {
            running.withLock {
                val folder = store.current().folderId ?: return@withLock
                firstMerge.value = null
                busy.value = true
                try {
                    run(folder, MergeMode.FIRST_CONNECT)
                } finally {
                    busy.value = false
                }
            }
        }
    }

    /** The owner turned the first merge down: nothing changes on either side, and Drive stays disconnected. */
    fun cancelFirstMerge() {
        firstMerge.value = null
        disconnect()
    }

    /**
     * The owner's answer to an issue: [accept] applies Drive's change (an
     * empty list) or replaces an unreadable file with this device's copy;
     * declining an empty list keeps this device's shows and puts them back
     * on Drive. Sync runs at once with the answer.
     */
    fun resolve(
        issue: SyncIssue,
        accept: Boolean,
    ) {
        scope.launch {
            when (issue) {
                is SyncIssue.EmptyLibrary -> {
                    if (accept) approvals.update { it + Approval.EmptyLibrary } else keepAllShows()
                }

                is SyncIssue.Unreadable -> {
                    if (accept) approvals.update { it + Approval.ReplaceUnreadable(issue.fileName) }
                }

                is SyncIssue.Newer, is SyncIssue.CannotWrite -> {
                    // Nothing to answer: an update of Sonic settles these.
                }
            }
            sync(Trigger.MANUAL)
        }
    }

    /**
     * Stops syncing: forgets the folder, the cached copies and this phone's
     * sign-in. The library stays on this device and in Drive, and the other
     * devices stay connected.
     */
    fun disconnect() {
        scope.launch {
            running.withLock {
                store.disconnect()
                cache.clear()
                approvals.value = emptySet()
                firstMerge.value = null
                connectError.value = null
                access.forget()
                log.i("Drive disconnected")
            }
        }
    }

    private suspend fun continueConnect() =
        running.withLock {
            busy.value = true
            try {
                val account = drive.accountEmail()
                val folder =
                    drive.findFolder(FOLDER_NAME)
                        ?: drive.createFolder(FOLDER_NAME).also { log.i("created the Sonic folder") }
                val before = store.current()
                if (before.folderId != folder.id) cache.clear()
                store.connect(folder.id, account)
                if (before.connected && before.folderId == folder.id) {
                    // Signing in again to the folder already in use: no first merge.
                    run(folder.id, MergeMode.SYNC)
                    return@withLock
                }
                val preview = engine.preview(folder.id)
                // Ask only when both sides hold a library and the merge would add to one of
                // them; reconnecting to a folder that already matches this device has nothing to ask.
                val gains = preview.addedHere.total + preview.addedToDrive.total
                if (preview.deviceHadData && preview.driveHadData && gains > 0) {
                    log.i("first connect: both sides have a library; asking the owner")
                    firstMerge.value = preview
                } else {
                    run(folder.id, MergeMode.FIRST_CONNECT)
                }
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (error: Exception) {
                log.w(error, "connecting Drive failed")
                connectError.value = describe(error).second ?: "Connecting failed."
            } finally {
                busy.value = false
            }
        }

    /** Runs the engine and records the outcome. Called with [running] held. */
    private suspend fun run(
        folderId: String,
        mode: MergeMode,
    ): Outcome {
        val taken = approvals.value
        return try {
            val report = engine.sync(folderId, mode, taken)
            approvals.update { it - taken }
            val offset = drive.serverClockOffsetMillis()
            clock.setServerOffset(offset)
            // The report's fingerprint, not one taken now: that would count a change made
            // during the upload as sent.
            store.synced(clock.nowMillis(), report.issues, offset, report.fingerprint)
            finished.tryEmit(Unit)
            if (report.toRefresh.isNotEmpty()) scope.launch { refreshShows(report.toRefresh) }
            // Keys that changed here mid-sync go in the next one.
            if (report.deferred > 0) scheduleSync()
            Outcome.SYNCED
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (gone: SyncFolderGoneException) {
            log.w("sync stopped: %s", gone.message)
            store.disconnect(SyncProblem.FOLDER_GONE)
            cache.clear()
            Outcome.FAILED
        } catch (error: Exception) {
            val (problem, detail) = describe(error)
            log.w(error, "sync failed: %s", problem)
            store.failed(problem, detail)
            if (error is DriveException && error.retryable) {
                scheduleSync()
                Outcome.RETRY_LATER
            } else {
                Outcome.FAILED
            }
        }
    }

    /** A failure as the problem Settings shows, with Drive's own words where they help. */
    private fun describe(error: Exception): Pair<SyncProblem, String?> =
        when (error) {
            is DriveException.SignInRequired -> {
                SyncProblem.SIGN_IN to error.message
            }

            is DriveException.RateLimited, is DriveException.Unavailable, is DriveException.NotFound -> {
                SyncProblem.OFFLINE to
                    error.message
            }

            is DriveException.Refused if error.reason in API_OFF_REASONS -> {
                SyncProblem.API_OFF to error.message
            }

            is DriveException.Refused if error.reason == "storageQuotaExceeded" -> {
                SyncProblem.DRIVE_FULL to
                    error.message
            }

            is IOException -> {
                SyncProblem.REFUSED to error.message
            }

            else -> {
                SyncProblem.REFUSED to (error.message ?: error.javaClass.simpleName)
            }
        }

    companion object {
        /** The folder in the owner's Drive (plan, "The Drive folder"). */
        const val FOLDER_NAME = "Sonic"

        /** How long the library has to stay unchanged before a change is synced. */
        val CHANGE_QUIET_MILLIS = TimeUnit.SECONDS.toMillis(30)

        private val API_OFF_REASONS = setOf("accessNotConfigured", "SERVICE_DISABLED")
    }
}
