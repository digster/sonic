package io.github.digster.sonic

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import io.github.digster.sonic.core.data.ShowSettings
import io.github.digster.sonic.core.data.download.AutoDownload
import io.github.digster.sonic.core.playback.SoundSettings
import io.github.digster.sonic.settings.Settings
import io.github.digster.sonic.ui.settings.SettingsActions
import io.github.digster.sonic.ui.settings.SettingsScreen
import io.github.digster.sonic.ui.settings.SettingsStatus
import io.github.digster.sonic.ui.show.ShowScreen
import io.github.digster.sonic.ui.show.ShowUiState
import io.github.digster.sonic.ui.show.skipAbove
import io.github.digster.sonic.ui.show.skipBelow
import io.github.digster.sonic.ui.theme.Look
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.util.concurrent.TimeUnit

/** The new-episodes part of Settings, and a show's own choices. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class RefreshScreensTest {
    @get:Rule
    val compose = createComposeRule()

    private class Recorder : SettingsActions {
        val calls = mutableListOf<String>()

        override fun setRefreshInterval(minutes: Int) {
            calls += "interval=$minutes"
        }

        override fun refreshNow() {
            calls += "refresh"
        }

        override fun setKeepAwake(on: Boolean) {
            calls += "awake=$on"
        }

        override fun openSamsungSleepingApps() {
            calls += "samsung"
        }

        override fun setSkipBack(seconds: Int) {
            calls += "back=$seconds"
        }

        override fun setSkipForward(seconds: Int) {
            calls += "forward=$seconds"
        }

        override fun setSound(sound: SoundSettings) = Unit

        override fun setSkipAds(value: Boolean) = Unit

        override fun setLook(look: Look) = Unit

        override fun setNotifyNewEpisodes(value: Boolean) {
            calls += "notify=$value"
        }

        override fun allowNotifications() {
            calls += "allow"
        }

        override fun setWifiOnly(value: Boolean) = Unit

        override fun setAutoDownload(value: AutoDownload) = Unit

        override fun setRemoveAfterPlaying(value: Boolean) = Unit
    }

    private val now = 1_800_000_000_000L

    private fun show(
        settings: Settings = Settings(),
        status: SettingsStatus = SettingsStatus(lastRefreshAt = now - TimeUnit.MINUTES.toMillis(5)),
    ): Recorder {
        val actions = Recorder()
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                SettingsScreen(settings, status, "0.1.0", actions, onBack = {}, nowMillis = { now })
            }
        }
        return actions
    }

    @Test
    fun `the check interval shows with the last check, and a dialog changes it`() {
        val actions = show()
        compose.onNodeWithText("Every 5 hours").assertIsDisplayed()
        compose.onNodeWithText("Last checked 5 minutes ago").assertIsDisplayed()
        compose.onNodeWithText("Check for new episodes").performClick()
        compose.onNode(hasText("Every 5 hours") and hasAnyAncestor(isDialog())).assertIsDisplayed()
        compose.onNode(hasText("Every 15 minutes") and hasAnyAncestor(isDialog())).assertIsDisplayed()
        compose.onNodeWithText("Once a day").performClick()
        assertEquals(listOf("interval=1440"), actions.calls)
    }

    @Test
    fun `before the first check Settings says so, and off reads as only on demand`() {
        show(settings = Settings(refreshIntervalMinutes = 0), status = SettingsStatus())
        compose.onNodeWithText("Not checked yet").assertIsDisplayed()
        compose.onNodeWithText("Only when I refresh or open Sonic").assertIsDisplayed()
    }

    @Test
    fun `notifications switch off and on when Android allows them`() {
        val actions = show()
        val switch = compose.onNode(isToggleable() and hasText("Notify about new episodes", substring = true))
        switch.assertIsOn()
        switch.performClick()
        assertEquals(listOf("notify=false"), actions.calls)
    }

    @Test
    fun `when Android blocks notifications the row says so and turning it on asks`() {
        val actions = show(status = SettingsStatus(notificationsAllowed = false))
        compose.onNodeWithText("Notifications are off for Sonic", substring = true).assertIsDisplayed()
        val switch = compose.onNode(isToggleable() and hasText("Notify about new episodes", substring = true))
        switch.assertIsOff()
        switch.performClick()
        assertEquals(listOf("allow"), actions.calls)
    }

    @Test
    fun `check now runs a check, and a running one shows instead of the button`() {
        val actions = show()
        compose.onNodeWithText("Check now").performClick()
        assertEquals(listOf("refresh"), actions.calls)
    }

    @Test
    fun `while a check runs there is no button to start another`() {
        show(status = SettingsStatus(refreshing = true))
        compose.onNodeWithText("Check now").assertDoesNotExist()
    }

    @Test
    fun `keep awake shows what Android allows and asks for it`() {
        val actions = show(status = SettingsStatus(backgroundUnrestricted = false))
        val switch = compose.onNode(isToggleable() and hasText("Keep Sonic awake", substring = true))
        switch.performScrollTo().assertIsOff()
        switch.performClick()
        assertEquals(listOf("awake=true"), actions.calls)
    }

    @Test
    fun `Samsung's list is offered only on a phone that has it`() {
        show()
        compose.onNodeWithText("Never sleeping apps (Samsung)").assertDoesNotExist()
    }

    @Test
    fun `on a Samsung phone the sleeping-apps list opens from Settings`() {
        val actions = show(status = SettingsStatus(samsungSleepingApps = true))
        compose.onNodeWithText("Never sleeping apps (Samsung)").performScrollTo().performClick()
        assertEquals(listOf("samsung"), actions.calls)
    }

    @Test
    fun `a show's choices start from its own and save what is picked`() {
        var saved: ShowSettings? = null
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                ShowScreen(
                    state = ShowUiState(podcast.copy(notifyNewEpisodes = false), emptyList()),
                    onBack = {},
                    onUnfollow = {},
                    onEpisode = {},
                    onSettings = { saved = it },
                )
            }
        }
        compose.onNodeWithContentDescription("More").performClick()
        compose.onNodeWithText("Show settings").performClick()
        // The show's own "Off" for notifications is already chosen; pick "Newest" for downloads.
        compose.onNodeWithText("Newest").performScrollTo().performClick()
        compose.onNodeWithText("Save").performClick()
        assertEquals(ShowSettings(notifyNewEpisodes = false, autoDownload = "latest"), saved)
    }

    @Test
    fun `a show gets a speed and skips of its own, starting from the general speed`() {
        var saved: ShowSettings? = null
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                ShowScreen(
                    state = ShowUiState(podcast.copy(skipOutroSec = 60), emptyList()),
                    onBack = {},
                    onUnfollow = {},
                    onEpisode = {},
                    generalSpeed = 1.5,
                    onSettings = { saved = it },
                )
            }
        }
        compose.onNodeWithContentDescription("More").performClick()
        compose.onNodeWithText("Show settings").performClick()
        compose.onNodeWithText("1.5×", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Its own speed").performClick()
        compose.onNodeWithContentDescription("More: Speed").performClick()
        compose.onNodeWithText("1.6×").assertIsDisplayed()
        repeat(3) { compose.onNodeWithContentDescription("More: Skip at the start").performScrollTo().performClick() }
        compose.onNodeWithText("15 s").assertExists()
        // Steps are longer past a minute, and the same ones going back.
        compose.onNodeWithContentDescription("More: Skip at the end").performScrollTo().performClick()
        compose.onNodeWithText("1 min 15 s").assertExists()
        compose.onNodeWithContentDescription("Less: Skip at the end").performClick().performClick()
        compose.onNodeWithText("55 s").assertExists()
        compose.onNodeWithText("Save").performClick()
        assertEquals(ShowSettings(playbackSpeed = 1.6, skipIntroSec = 15, skipOutroSec = 55), saved)
    }

    @Test
    fun `the skip steppers stop at none and at the longest`() {
        assertEquals(5, skipAbove(null))
        assertEquals(null, skipBelow(null))
        assertEquals(0, skipBelow(5)) // none
        assertEquals(600, skipAbove(570))
        assertEquals(null, skipAbove(600))
        // A length from elsewhere goes to the nearest step on that side.
        assertEquals(45, skipAbove(42))
        assertEquals(40, skipBelow(42))
    }

    @Test
    fun `a show without choices of its own starts at As in Settings for both`() {
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                ShowScreen(ShowUiState(podcast, emptyList()), onBack = {}, onUnfollow = {}, onEpisode = {})
            }
        }
        compose.onNodeWithContentDescription("More").performClick()
        compose.onNodeWithText("Show settings").performClick()
        val defaults = compose.onAllNodesWithText("As in Settings")
        defaults[0].assertIsSelected()
        defaults[1].assertIsSelected()
    }
}
