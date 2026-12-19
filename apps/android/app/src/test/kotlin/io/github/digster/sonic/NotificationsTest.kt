package io.github.digster.sonic

import android.Manifest
import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import androidx.test.core.app.ApplicationProvider
import io.github.digster.sonic.core.data.NewEpisode
import io.github.digster.sonic.core.data.NewEpisodes
import io.github.digster.sonic.refresh.NewEpisodeNotifier
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** New-episode notifications, read back from Robolectric's notification manager. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = Application::class)
class NotificationsTest {
    private val app: Application = ApplicationProvider.getApplicationContext()
    private val manager = app.getSystemService(NotificationManager::class.java)
    private val notifier = NewEpisodeNotifier(app)

    private fun show(
        id: String,
        title: String,
        vararg episodes: String,
        notify: Boolean? = null,
    ) = NewEpisodes(id, title, notify, null, episodes.map { NewEpisode(it, "Episode $it", 1_000L) })

    private val posted get() = shadowOf(manager).allNotifications
    private val Notification.title get() = extras.getString(Notification.EXTRA_TITLE)
    private val Notification.text get() = extras.getCharSequence(Notification.EXTRA_TEXT)?.toString()

    @Before
    fun setUp() {
        notifier.createChannel()
    }

    @Test
    fun `nothing is posted without permission`() {
        assertEquals(0, notifier.notify(listOf(show("p1", "Harbour Lights", "a")), notifyByDefault = true))
        assertTrue(posted.isEmpty())
    }

    @Test
    fun `each show that wants it gets a notification that opens it, grouped under a summary`() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        val found =
            listOf(
                show("p1", "Harbour Lights", "a"),
                show("p2", "Copper Hour", "b", "c"),
                show("p3", "Quiet Circuit", "d", notify = false), // the show said no
            )
        assertEquals(2, notifier.notify(found, notifyByDefault = true))

        val shows = posted.filter { it.flags and Notification.FLAG_GROUP_SUMMARY == 0 }
        assertEquals(setOf("Harbour Lights", "Copper Hour"), shows.map { it.title }.toSet())
        assertEquals("Episode a", shows.single { it.title == "Harbour Lights" }.text)
        assertEquals("2 new episodes", shows.single { it.title == "Copper Hour" }.text)
        assertEquals(NewEpisodeNotifier.CHANNEL_ID, shows.first().channelId)
        val opens = shadowOf(shows.single { it.title == "Copper Hour" }.contentIntent).savedIntent
        assertEquals("p2", opens.getStringExtra(MainActivity.EXTRA_PODCAST_ID))

        val summary = posted.single { it.flags and Notification.FLAG_GROUP_SUMMARY != 0 }
        assertEquals("New episodes from 2 shows", summary.title)
    }

    @Test
    fun `the setting decides for shows without a choice of their own`() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        val found = listOf(show("p1", "Harbour Lights", "a"), show("p2", "Copper Hour", "b", notify = true))
        assertEquals(1, notifier.notify(found, notifyByDefault = false))
        assertEquals("Copper Hour", posted.single().title)
    }

    @Test
    fun `a long list shows the newest five and says how many more`() {
        shadowOf(app).grantPermissions(Manifest.permission.POST_NOTIFICATIONS)
        notifier.notify(listOf(show("p1", "Harbour Lights", "1", "2", "3", "4", "5", "6", "7")), notifyByDefault = true)
        val notification = posted.single()
        assertEquals("7 new episodes", notification.text)
        assertEquals("and 2 more", notification.extras.getCharSequence(Notification.EXTRA_SUMMARY_TEXT).toString())
        assertEquals(5, notification.extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)!!.size)
    }
}
