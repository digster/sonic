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
import io.github.digster.sonic.core.data.download.AutoDownload
import io.github.digster.sonic.settings.Settings
import io.github.digster.sonic.ui.settings.SettingsActions
import io.github.digster.sonic.ui.settings.SettingsScreen
import io.github.digster.sonic.ui.show.ShowScreen
import io.github.digster.sonic.ui.show.ShowUiState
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

        override fun setRefreshInterval(hours: Int) {
            calls += "interval=$hours"
        }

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
        lastRefreshAt: Long? = now - TimeUnit.MINUTES.toMillis(5),
        allowed: Boolean = true,
    ): Recorder {
        val actions = Recorder()
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                SettingsScreen(settings, lastRefreshAt, allowed, "0.1.0", actions, onBack = {}, nowMillis = { now })
            }
        }
        return actions
    }

    @Test
    fun `the check interval shows with the last check, and a dialog changes it`() {
        val actions = show()
        compose.onNodeWithText("Every 3 hours").assertIsDisplayed()
        compose.onNodeWithText("Last checked 5 minutes ago").assertIsDisplayed()
        compose.onNodeWithText("Check for new episodes").performClick()
        compose.onNode(hasText("Every 3 hours") and hasAnyAncestor(isDialog())).assertIsDisplayed()
        compose.onNodeWithText("Once a day").performClick()
        assertEquals(listOf("interval=24"), actions.calls)
    }

    @Test
    fun `before the first check Settings says so, and off reads as only on demand`() {
        show(settings = Settings(refreshIntervalHours = 0), lastRefreshAt = null)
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
        val actions = show(allowed = false)
        compose.onNodeWithText("Notifications are off for Sonic", substring = true).assertIsDisplayed()
        val switch = compose.onNode(isToggleable() and hasText("Notify about new episodes", substring = true))
        switch.assertIsOff()
        switch.performClick()
        assertEquals(listOf("allow"), actions.calls)
    }

    @Test
    fun `a show's choices start from its own and save what is picked`() {
        var saved: Pair<Boolean?, String?>? = null
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                ShowScreen(
                    state = ShowUiState(podcast.copy(notifyNewEpisodes = false), emptyList()),
                    onBack = {},
                    onUnfollow = {},
                    onEpisode = {},
                    onShowChoices = { notify, autoDownload -> saved = notify to autoDownload },
                )
            }
        }
        compose.onNodeWithContentDescription("More").performClick()
        compose.onNodeWithText("Notifications and downloads").performClick()
        // The show's own "Off" for notifications is already chosen; pick "Newest" for downloads.
        compose.onNodeWithText("Newest").performClick()
        compose.onNodeWithText("Save").performClick()
        assertEquals(false to "latest", saved)
    }

    @Test
    fun `a show without choices of its own starts at As in Settings for both`() {
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                ShowScreen(ShowUiState(podcast, emptyList()), onBack = {}, onUnfollow = {}, onEpisode = {})
            }
        }
        compose.onNodeWithContentDescription("More").performClick()
        compose.onNodeWithText("Notifications and downloads").performClick()
        val defaults = compose.onAllNodesWithText("As in Settings")
        defaults[0].assertIsSelected()
        defaults[1].assertIsSelected()
    }
}
