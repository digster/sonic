package io.github.digster.sonic.download

import android.content.Context
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import io.github.digster.sonic.core.data.db.DownloadState
import io.github.digster.sonic.core.data.download.DownloadException
import io.github.digster.sonic.core.data.download.DownloadRepository
import io.github.digster.sonic.core.data.download.EpisodeDownloader
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.logging.LogCategory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** What a download job needs, supplied by the application (as the playback service's environment is). */
interface DownloadEnvironment {
    val repository: DownloadRepository
    val downloader: EpisodeDownloader

    interface Provider {
        val downloadEnvironment: DownloadEnvironment
    }
}

/**
 * One episode's download, as a WorkManager job. The system runs it when its
 * network constraint holds, may stop it (after about ten minutes, or when
 * Wi-Fi goes) and runs it again later; [EpisodeDownloader] resumes where it
 * stopped. A failure worth retrying is retried with backoff a few times before
 * the download is marked failed.
 */
class DownloadWorker(
    context: Context,
    params: WorkerParameters,
) : CoroutineWorker(context, params) {
    private val log get() = LogCategory.DOWNLOADS.log

    override suspend fun doWork(): Result {
        val ref = refOf(inputData.getString(KEY_PODCAST), inputData.getString(KEY_GUID)) ?: return Result.failure()
        val environment = (applicationContext as DownloadEnvironment.Provider).downloadEnvironment
        val repository = environment.repository
        // Removed since it was scheduled, or already done: nothing to do.
        val download = repository.get(ref) ?: return Result.success()
        if (download.state == DownloadState.DONE) return Result.success()
        repository.started(ref)
        val target = repository.fileFor(download)
        return try {
            val bytes =
                coroutineScope {
                    // Progress arrives on the transfer's thread; the latest value is written, older ones dropped.
                    val progress = MutableStateFlow<Pair<Long, Long?>?>(null)
                    val writer =
                        launch {
                            progress.filterNotNull().collect { (done, total) ->
                                repository.progress(ref, done, total)
                            }
                        }
                    try {
                        environment.downloader.download(download.url, target, PROGRESS_EVERY_MILLIS) { done, total ->
                            progress.value = done to total
                        }
                    } finally {
                        writer.cancel()
                    }
                }
            if (repository.get(ref) == null) {
                // Removed while it was downloading: the file has no record to belong to.
                target.delete()
            } else {
                repository.finished(ref, bytes)
                log.i("downloaded %s", ref.guid)
            }
            Result.success()
        } catch (error: DownloadException) {
            if (error.retryable && runAttemptCount + 1 < MAX_ATTEMPTS) {
                log.w("download of %s will be retried: %s", ref.guid, error.message)
                repository.requeued(ref)
                Result.retry()
            } else {
                repository.failed(ref, error.message ?: "failed")
                Result.failure()
            }
        } catch (cancelled: CancellationException) {
            // Stopped by the system (or the download was removed): back in line, part file kept.
            withContext(NonCancellable) { repository.requeued(ref) }
            throw cancelled
        }
    }

    companion object {
        const val KEY_PODCAST = "podcastId"
        const val KEY_GUID = "guid"

        /** Attempts in all, counting the first, before a retryable failure is final. */
        const val MAX_ATTEMPTS = 5
        private const val PROGRESS_EVERY_MILLIS = 1000L

        fun inputFor(ref: EpisodeRef) = workDataOf(KEY_PODCAST to ref.podcastId, KEY_GUID to ref.guid)

        private fun refOf(
            podcastId: String?,
            guid: String?,
        ): EpisodeRef? = if (podcastId != null && guid != null) EpisodeRef(podcastId, guid) else null
    }
}
