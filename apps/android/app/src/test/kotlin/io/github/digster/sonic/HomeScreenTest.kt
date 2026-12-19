package io.github.digster.sonic

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.ui.home.HomeScreen
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Compose UI tests on the JVM through Robolectric. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36]) // the phone's API level; Robolectric runs the code against its framework jar
class HomeScreenTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `an empty library shows the onboarding hint`() {
        compose.setContent { SonicTheme(dynamicColor = false) { HomeScreen() } }
        compose.onNodeWithText("Home").assertIsDisplayed()
        compose.onNodeWithText("No shows yet").assertIsDisplayed()
    }

    @Test
    fun `log categories use the shared tag names`() {
        assertEquals(
            listOf("sonic.app", "sonic.sync", "sonic.feed", "sonic.player", "sonic.downloads"),
            LogCategory.entries.map { it.tag },
        )
    }
}
