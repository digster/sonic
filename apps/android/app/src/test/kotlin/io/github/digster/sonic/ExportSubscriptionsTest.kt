package io.github.digster.sonic

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.ui.library.AddShowState
import io.github.digster.sonic.ui.library.LibraryScreen
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Exporting the followed shows from Library's menu; the file itself is `:core:data`'s `OpmlExportTest`. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class ExportSubscriptionsTest {
    @get:Rule
    val compose = createComposeRule()

    private var exports = 0

    private fun menu(podcasts: List<PodcastEntity>) {
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                LibraryScreen(
                    podcasts = podcasts,
                    refreshing = false,
                    addShow = AddShowState(),
                    onRefresh = {},
                    onOpenShow = {},
                    onOpenAddShow = {},
                    onCloseAddShow = {},
                    onSubscribe = {},
                    onImportOpml = {},
                    playlists = emptyList(),
                    onOpenPlaylist = {},
                    onCreatePlaylist = {},
                    onImportPlaylists = {},
                    onExportOpml = { exports++ },
                )
            }
        }
        compose.onNodeWithContentDescription("More").performClick()
    }

    @Test
    fun `it says what the file may give away before a place is chosen`() {
        menu(listOf(podcast))
        compose.onNodeWithText("Export subscriptions (OPML)").performClick()
        compose.onNodeWithText("private feed", substring = true).assertIsDisplayed()
        assertEquals(0, exports)
        compose.onNodeWithText("Choose where").performClick()
        compose.onNodeWithText("private feed", substring = true).assertDoesNotExist()
        assertEquals(1, exports)
    }

    @Test
    fun `cancelling exports nothing`() {
        menu(listOf(podcast))
        compose.onNodeWithText("Export subscriptions (OPML)").performClick()
        compose.onNodeWithText("Cancel").performClick()
        compose.onNodeWithText("private feed", substring = true).assertDoesNotExist()
        assertEquals(0, exports)
    }

    @Test
    fun `without shows there is nothing to export`() {
        menu(emptyList())
        compose.onNodeWithText("Import subscriptions (OPML)").assertIsDisplayed()
        compose.onNodeWithText("Export subscriptions (OPML)").assertDoesNotExist()
    }
}
