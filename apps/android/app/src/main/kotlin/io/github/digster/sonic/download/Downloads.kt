package io.github.digster.sonic.download

import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import io.github.digster.sonic.core.data.RefreshResult
import io.github.digster.sonic.core.data.db.DownloadEntity
import io.github.digster.sonic.core.data.download.DownloadRepository
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.settings.SettingsRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import java.util.concurrent.TimeUnit

/**
 * Downloads as the app sees them: asking for one schedules a job, with the
 * network the settings allow; removing one cancels its job and deletes the
 * file. [start] keeps things in step for as long as the process lives.
 */
class Downloads(
    workManager: () -> WorkManager,
    private val repository: DownloadRepository,
    private val settings: SettingsRepository,
) {
    private val log get() = LogCategory.DOWNLOADS.log
    private val workManager by lazy(workManager)

    /** Downloads an episode. Returns false when it is already here or on its way, or its audio is unknown. */
    suspend fun download(
        ref: EpisodeRef,
        automatic: Boolean = false,
    ): Boolean {
        val download = repository.request(ref, automatic) ?: return false
        schedule(download, ExistingWorkPolicy.REPLACE)
        return true
    }

    /** Cancels a download on its way, or deletes a finished one. */
    suspend fun remove(ref: EpisodeRef) {
        repository.remove(ref)
        workManager.cancelUniqueWork(workName(ref))
    }

    /** Downloads what a refresh found, as each show (or the default in Settings) asks. */
    suspend fun afterRefresh(results: List<RefreshResult>) {
        val picks = repository.automaticPicks(results, settings.current().autoDownload)
        picks.forEach { download(it, automatic = true) }
        if (picks.isNotEmpty()) log.i("automatic downloads: %d new episodes", picks.size)
    }

    /**
     * Run once per process. Brings records and files back in step, schedules
     * what was waiting (WorkManager keeps jobs across restarts; this covers
     * a cleared job list), reschedules when Wi-Fi only changes, and removes
     * played downloads when that setting is on.
     */
    fun start(scope: CoroutineScope) {
        scope.launch {
            repository.reconcile()
            reschedule(ExistingWorkPolicy.KEEP)
        }
        scope.launch {
            // The first value is the current one; only changes need new constraints.
            settings.settings
                .map { it.wifiOnly }
                .distinctUntilChanged()
                .drop(1)
                .collect { reschedule(ExistingWorkPolicy.REPLACE) }
        }
        scope.launch {
            combine(repository.observePlayedDone(), settings.settings.map { it.removeAfterPlaying }) { played, remove ->
                if (remove) played else emptyList()
            }.collect { played ->
                played.forEach {
                    log.i("removing played download %s", it.episodeGuid)
                    remove(EpisodeRef(it.podcastId, it.episodeGuid))
                }
            }
        }
    }

    /** Schedules every unfinished download again, with the network the settings now allow. */
    private suspend fun reschedule(policy: ExistingWorkPolicy) {
        repository.unfinished().forEach { schedule(it, policy) }
    }

    private suspend fun schedule(
        download: DownloadEntity,
        policy: ExistingWorkPolicy,
    ) {
        val ref = EpisodeRef(download.podcastId, download.episodeGuid)
        val request =
            OneTimeWorkRequestBuilder<DownloadWorker>()
                .setInputData(DownloadWorker.inputFor(ref))
                .setConstraints(constraints(settings.current().wifiOnly))
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, BACKOFF_SECONDS, TimeUnit.SECONDS)
                .addTag(TAG)
                .build()
        workManager.enqueueUniqueWork(workName(ref), policy, request)
    }

    companion object {
        const val TAG = "download"
        private const val BACKOFF_SECONDS = 30L

        /** One job per episode, so asking twice never downloads twice. */
        fun workName(ref: EpisodeRef) = "download:${ref.podcastId}/${ref.guid}"

        /** Wi-Fi only means any unmetered network (Wi-Fi, Ethernet); storage must not be low. */
        fun constraints(wifiOnly: Boolean): Constraints =
            Constraints
                .Builder()
                .setRequiredNetworkType(if (wifiOnly) NetworkType.UNMETERED else NetworkType.CONNECTED)
                .setRequiresStorageNotLow(true)
                .build()
    }
}
