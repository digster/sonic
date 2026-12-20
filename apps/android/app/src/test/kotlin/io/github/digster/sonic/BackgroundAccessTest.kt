package io.github.digster.sonic

import android.app.Application
import android.content.ComponentName
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import android.provider.Settings
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.core.app.ApplicationProvider
import io.github.digster.sonic.battery.BackgroundAccess
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.ui.home.BackgroundStep
import io.github.digster.sonic.ui.home.HomeScreen
import io.github.digster.sonic.ui.home.HomeUiState
import io.github.digster.sonic.ui.home.groupByShow
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** The battery step: what Sonic reads from Android and Samsung, and the Home card that asks. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class BackgroundAccessTest {
    @get:Rule
    val compose = createComposeRule()

    private val app: Application = ApplicationProvider.getApplicationContext()
    private val access = BackgroundAccess(app)

    @Test
    fun `the battery exemption is read from Android`() {
        assertFalse(access.isUnrestricted())
        shadowOf(app.getSystemService(PowerManager::class.java)).setIgnoringBatteryOptimizations(app.packageName, true)
        assertTrue(access.isUnrestricted())
    }

    @Test
    fun `asking for it uses Android's own dialog for Sonic`() {
        val ask = access.askUnrestricted()
        assertEquals(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, ask.action)
        assertEquals("package:${app.packageName}", ask.dataString)
    }

    @Test
    fun `Samsung's list is opened by its documented deep link, when the phone has it`() {
        val list = access.samsungNeverSleeping()
        assertEquals("com.samsung.android.sm.ACTION_OPEN_CHECKABLE_LISTACTIVITY", list.action)
        assertEquals("com.samsung.android.lool", list.`package`)
        assertEquals(2, list.getIntExtra("activity_type", -1))

        assertFalse(access.hasSamsungSleepingApps()) // not a Samsung phone
        // Install a stand-in for Samsung's activity that answers the deep link.
        val component = ComponentName("com.samsung.android.lool", "com.samsung.android.lool.SleepingAppsActivity")
        shadowOf(app.packageManager).apply {
            addActivityIfNotPresent(component)
            addIntentFilterForActivity(
                component,
                IntentFilter("com.samsung.android.sm.ACTION_OPEN_CHECKABLE_LISTACTIVITY").apply {
                    addCategory(Intent.CATEGORY_DEFAULT)
                },
            )
        }
        assertTrue(access.hasSamsungSleepingApps())
    }

    private val row = EpisodeRow(podcast.id, "a", "Episode A", 0, 2640, null, "Harbour Lights", null, null, false)

    private fun home(step: BackgroundStep?): MutableList<String> {
        val calls = mutableListOf<String>()
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                HomeScreen(
                    HomeUiState(true, emptyList(), groupByShow(listOf(row))),
                    onEpisode = {},
                    backgroundStep = step,
                    onBackgroundStep = { calls += "act" },
                    onDismissBackgroundStep = { calls += "dismiss" },
                )
            }
        }
        return calls
    }

    @Test
    fun `Home asks to let Sonic run in the background, and can be put off`() {
        val calls = home(BackgroundStep.ALLOW_BACKGROUND)
        compose.onNodeWithText("Keep new episodes coming").assertIsDisplayed()
        compose.onNodeWithText("Allow").performClick()
        compose.onNodeWithText("Not now").performClick()
        assertEquals(listOf("act", "dismiss"), calls)
    }

    @Test
    fun `on a Samsung phone the next step opens the never-sleeping list`() {
        val calls = home(BackgroundStep.SAMSUNG_NEVER_SLEEPING)
        compose.onNodeWithText("Never sleeping apps", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Open the list").performClick()
        assertEquals(listOf("act"), calls)
    }

    @Test
    fun `with nothing to ask there is no card`() {
        home(null)
        compose.onNodeWithText("Keep new episodes coming").assertDoesNotExist()
    }
}
