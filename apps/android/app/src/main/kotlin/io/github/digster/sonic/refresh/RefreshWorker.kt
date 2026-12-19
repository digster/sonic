package io.github.digster.sonic.refresh

import android.content.Context
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.settings.SettingsRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import java.util.concurrent.TimeUnit

/**
 * The background check for new episodes, run by WorkManager every few hours
 * (Settings). Feeds that fail are logged by the refresh and tried next time;
 * the job itself only fails when the check cannot run at all.
 */
class RefreshWorker(
    context: Context,
    params: WorkerParameters,
) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val refresher = (applicationContext as Refresher.Provider).refresher
        return try {
            refresher.refreshAll(Refresher.Trigger.SCHEDULED)
            Result.success()
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (error: Exception) {
            // A periodic job that fails simply runs again next period.
            LogCategory.FEED.log.e(error, "background refresh failed")
            Result.failure()
        }
    }
}

/**
 * Keeps the periodic job in step with Settings: one unique job, rescheduled
 * when the interval changes and cancelled when checks are "only when I refresh".
 */
class RefreshScheduler(
    workManager: () -> WorkManager,
    private val settings: SettingsRepository,
) {
    private val workManager by lazy(workManager)

    fun start(scope: CoroutineScope) {
        scope.launch {
            settings.settings
                .map { it.refreshIntervalMinutes }
                .distinctUntilChanged()
                .collect { apply(it) }
        }
    }

    /** Schedules checks every [minutes] minutes, or none for 0. */
    fun apply(minutes: Int) {
        if (minutes == 0) {
            workManager.cancelUniqueWork(WORK_NAME)
            LogCategory.FEED.log.i("background refresh off")
            return
        }
        val request =
            PeriodicWorkRequestBuilder<RefreshWorker>(minutes.toLong(), TimeUnit.MINUTES)
                .setConstraints(
                    Constraints
                        .Builder()
                        .setRequiredNetworkType(NetworkType.CONNECTED)
                        .setRequiresBatteryNotLow(true)
                        .build(),
                )
                // Opening the app checks at once; the first background check can wait a period.
                .setInitialDelay(minutes.toLong(), TimeUnit.MINUTES)
                .addTag(WORK_NAME)
                .build()
        // UPDATE keeps an existing job's schedule and changes only its spec, so
        // starting the app every hour does not keep pushing the next check back.
        workManager.enqueueUniquePeriodicWork(WORK_NAME, ExistingPeriodicWorkPolicy.UPDATE, request)
        LogCategory.FEED.log.i("background refresh every %d min", minutes)
    }

    companion object {
        const val WORK_NAME = "refresh"
    }
}
