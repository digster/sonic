package io.github.digster.sonic.refresh

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import io.github.digster.sonic.MainActivity
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.NewEpisodes
import io.github.digster.sonic.logging.LogCategory

/**
 * New-episode notifications: one per show, grouped under a summary when
 * several shows have news, each opening its show. Shows decide for
 * themselves (`notifyNewEpisodes` in their subscription), else Settings does.
 *
 * Framework notification classes are enough here: the app's minimum SDK is
 * 36, so no compatibility layer is needed.
 */
class NewEpisodeNotifier(
    private val context: Context,
) {
    private val manager: NotificationManager = context.getSystemService(NotificationManager::class.java)
    private val log get() = LogCategory.FEED.log

    /** Creates the channel the listener sees in system settings; safe on every start. */
    fun createChannel() {
        val channel =
            NotificationChannel(
                CHANNEL_ID,
                context.getString(R.string.channel_new_episodes),
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply { description = context.getString(R.string.channel_new_episodes_body) }
        manager.createNotificationChannel(channel)
    }

    /** Whether a notification would reach the listener: permission granted and not switched off. */
    fun canNotify(): Boolean =
        context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED &&
            manager.areNotificationsEnabled()

    /** Posts the news of each show that wants it; returns how many shows were notified. */
    fun notify(
        found: List<NewEpisodes>,
        notifyByDefault: Boolean,
    ): Int {
        val shows = found.filter { it.notify ?: notifyByDefault }
        if (shows.isEmpty()) return 0
        if (!canNotify()) {
            log.i("new episodes in %d shows, but notifications are not allowed", shows.size)
            return 0
        }
        shows.forEach { manager.notify(it.podcastId, SHOW_NOTIFICATION, showNotification(it)) }
        // Android bundles a group by its summary; one show needs none.
        if (shows.size > 1) manager.notify(SUMMARY_NOTIFICATION, summary(shows))
        log.i("notified new episodes in %d shows", shows.size)
        return shows.size
    }

    private fun showNotification(show: NewEpisodes): Notification {
        val title = show.podcastTitle ?: context.getString(R.string.app_name)
        val count = show.episodes.size
        val builder =
            Notification
                .Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentTitle(title)
                .setContentIntent(open(show.podcastId))
                .setAutoCancel(true)
                .setGroup(GROUP)
                .setShowWhen(true)
                .setWhen(show.episodes.firstNotNullOfOrNull { it.publishedAt } ?: System.currentTimeMillis())
        if (count == 1) {
            builder.setContentText(show.episodes.single().title ?: title)
        } else {
            val style = Notification.InboxStyle()
            show.episodes.take(MAX_LINES).forEach { style.addLine(it.title ?: title) }
            if (count > MAX_LINES) {
                val more = count - MAX_LINES
                style.setSummaryText(context.resources.getQuantityString(R.plurals.more_episodes, more, more))
            }
            builder
                .setContentText(context.resources.getQuantityString(R.plurals.new_episodes_count, count, count))
                .setNumber(count)
                .setStyle(style)
        }
        return builder.build()
    }

    private fun summary(shows: List<NewEpisodes>): Notification {
        val style = Notification.InboxStyle()
        shows.take(MAX_LINES).forEach { show ->
            style.addLine(listOfNotNull(show.podcastTitle, show.episodes.first().title).joinToString(": "))
        }
        val title = context.resources.getQuantityString(R.plurals.new_episodes_shows, shows.size, shows.size)
        return Notification
            .Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setStyle(style.setBigContentTitle(title))
            .setContentIntent(open(null))
            .setAutoCancel(true)
            .setGroup(GROUP)
            .setGroupSummary(true)
            .build()
    }

    /** Opens Sonic (at the show, when given) in its existing task, without a second copy of the activity. */
    private fun open(podcastId: String?): PendingIntent {
        val intent =
            Intent(context, MainActivity::class.java)
                .addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP,
                )
                // Each show needs its own PendingIntent; extras alone do not tell them apart.
                .setIdentifier(podcastId?.let { "show:$it" } ?: "home")
                .apply { podcastId?.let { putExtra(MainActivity.EXTRA_PODCAST_ID, it) } }
        return PendingIntent.getActivity(
            context,
            0,
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    companion object {
        const val CHANNEL_ID = "new_episodes"
        private const val GROUP = "new_episodes"

        /** Per-show notifications are keyed by the show id as the tag, with this id. */
        private const val SHOW_NOTIFICATION = 1
        private const val SUMMARY_NOTIFICATION = 2
        private const val MAX_LINES = 5
    }
}
