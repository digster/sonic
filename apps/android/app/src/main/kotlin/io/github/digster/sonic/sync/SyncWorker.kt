package io.github.digster.sonic.sync

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import io.github.digster.sonic.logging.LogCategory
import kotlinx.coroutines.CancellationException
import java.util.concurrent.TimeUnit

/**
 * A sync in the background, after a change or a failed attempt: WorkManager
 * runs it once a network is there, and again with growing back-off while
 * Drive cannot be reached (plan, "Sync edge cases").
 */
class SyncWorker(
    context: Context,
    params: WorkerParameters,
) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val sync = (applicationContext as SyncCoordinator.Provider).sync
        return try {
            when (sync.sync(SyncCoordinator.Trigger.CHANGE)) {
                SyncCoordinator.Outcome.RETRY_LATER -> Result.retry()
                else -> Result.success()
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            LogCategory.SYNC.log.e(error, "background sync failed")
            Result.failure()
        }
    }

    companion object {
        const val WORK_NAME = "drive-sync"

        /**
         * Queues one sync. While one waits or runs, asking again changes nothing:
         * the waiting one will carry every change made before it starts.
         */
        fun schedule(workManager: WorkManager) {
            val request =
                OneTimeWorkRequestBuilder<SyncWorker>()
                    .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                    .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 1, TimeUnit.MINUTES)
                    .addTag(WORK_NAME)
                    .build()
            workManager.enqueueUniqueWork(WORK_NAME, ExistingWorkPolicy.KEEP, request)
        }
    }
}
