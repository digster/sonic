package io.github.digster.sonic

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.isFocused
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.model.SearchTerms
import io.github.digster.sonic.ui.library.AddShowState
import io.github.digster.sonic.ui.library.FolderEditorScreen
import io.github.digster.sonic.ui.library.FolderScreen
import io.github.digster.sonic.ui.library.LibraryScreen
import io.github.digster.sonic.ui.library.MoveToFolderDialog
import io.github.digster.sonic.ui.library.ShelvedShows
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Folders in Library, a folder's page, the editor, and moving a show. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class FoldersScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private fun show(
        id: String,
        title: String,
        folder: String? = null,
    ) = podcast.copy(id = id, title = title, folder = folder)

    private val shows =
        listOf(
            show("a", "Harbour Lights", "Sea"),
            show("b", "Morning Brief", "news"),
            show("c", "Slow Lathe"),
            show("d", "Tides", "Sea"),
        )

    private var opened: String? = null

    private fun library(podcasts: List<PodcastEntity>) =
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                LibraryScreen(
                    podcasts = podcasts,
                    refreshing = false,
                    addShow = AddShowState(),
                    onRefresh = {},
                    onOpenShow = { opened = "show $it" },
                    onOpenAddShow = {},
                    onCloseAddShow = {},
                    onSubscribe = {},
                    onImportOpml = {},
                    playlists = emptyList(),
                    onOpenPlaylist = {},
                    onCreatePlaylist = {},
                    onImportPlaylists = {},
                    onOpenFolder = { opened = "folder $it" },
                    onNewFolder = { opened = "editor" },
                )
            }
        }

    @Test
    fun `folders come first by name, whatever their case, then the shows in none`() {
        val shelved = ShelvedShows.of(shows)
        assertEquals(listOf("news", "Sea"), shelved.folders.map { it.name })
        assertEquals(listOf("a", "d"), shelved.folders[1].shows.map { it.id })
        assertEquals(listOf("c"), shelved.loose.map { it.id })
    }

    @Test
    fun `a search finds a show inside a folder, and folders by name`() {
        val tides = ShelvedShows.matching(shows, SearchTerms.of("tides"))
        assertEquals(emptyList<String>(), tides.folders.map { it.name })
        assertEquals(listOf("d"), tides.loose.map { it.id })
        assertEquals(listOf("Sea"), ShelvedShows.matching(shows, SearchTerms.of("sea")).folders.map { it.name })
    }

    @Test
    fun `Library shows a folder in place of its shows`() {
        library(shows)
        compose.onNodeWithText("Harbour Lights").assertDoesNotExist()
        compose.onNodeWithText("Slow Lathe").assertIsDisplayed()
        compose.onNodeWithText("2 shows").assertIsDisplayed()
        compose.onNodeWithText("Sea").performClick()
        assertEquals("folder Sea", opened)
    }

    @Test
    fun `a new folder is offered once there are shows to put in it`() {
        library(shows)
        compose.onNodeWithContentDescription("More").performClick()
        compose.onNodeWithText("New folder").performClick()
        assertEquals("editor", opened)
    }

    @Test
    fun `an empty library offers no folder`() {
        library(emptyList())
        compose.onNodeWithContentDescription("More").performClick()
        compose.onNodeWithText("New folder").assertDoesNotExist()
    }

    @Test
    fun `a folder's page closes once its last show is gone`() {
        var inFolder by mutableStateOf<List<PodcastEntity>?>(null)
        var closed = 0
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                FolderScreen("Sea", inFolder, onBack = { closed++ }, onOpenShow = {}, onEdit = {}, onRemove = {})
            }
        }
        compose.waitForIdle()
        assertEquals("still loading", 0, closed)
        inFolder = shows.take(1)
        compose.onNodeWithText("Harbour Lights").assertIsDisplayed()
        inFolder = emptyList()
        compose.waitForIdle()
        assertEquals(1, closed)
    }

    @Test
    fun `removing a folder asks first`() {
        var removed = false
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                FolderScreen("Sea", shows, onBack = {}, onOpenShow = {}, onEdit = {}, onRemove = { removed = true })
            }
        }
        compose.onNodeWithContentDescription("More").performClick()
        compose.onNodeWithText("Remove folder").performClick()
        assertEquals(false, removed)
        compose.onNodeWithText("Remove “Sea”?").assertIsDisplayed()
        compose.onNodeWithText("Remove folder").performClick()
        assertEquals(true, removed)
    }

    @Test
    fun `the editor starts from the folder as it is, and saves its name and shows`() {
        var saved: Pair<String, Set<String>>? = null
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                FolderEditorScreen("Sea", shows, onClose = {}, onSave = { name, members -> saved = name to members })
            }
        }
        compose.onNodeWithText("Harbour Lights").assertIsOn()
        compose.onNodeWithText("Slow Lathe").assertIsOff()
        compose.onNodeWithText("In news").assertIsDisplayed()
        compose.onNodeWithText("Harbour Lights").performClick()
        compose.onNodeWithText("Slow Lathe").performClick()
        compose.onNode(hasSetTextAction()).performTextReplacement("The sea")
        compose.onNodeWithText("Save").performClick()
        assertEquals("The sea" to setOf("c", "d"), saved)
    }

    @Test
    fun `searching the editor's shows keeps the ticks of those out of sight`() {
        var saved: Set<String>? = null
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                FolderEditorScreen("Sea", shows, onClose = {}, onSave = { _, members -> saved = members })
            }
        }
        compose.onNodeWithContentDescription("Search shows").performClick()
        compose.onNode(hasSetTextAction() and isFocused()).performTextInput("lathe")
        compose.onNodeWithText("Harbour Lights").assertDoesNotExist()
        compose.onNodeWithText("Slow Lathe").performClick()
        compose.onNodeWithText("Save").performClick()
        assertEquals(setOf("a", "c", "d"), saved)
    }

    @Test
    fun `a new folder needs a name and a show`() {
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                FolderEditorScreen(null, shows, onClose = {}, onSave = { _, _ -> }, adding = "c")
            }
        }
        compose.onNodeWithText("Slow Lathe").assertIsOn()
        compose.onNodeWithText("Save").assertIsNotEnabled()
        compose.onNode(hasSetTextAction()).performTextInput("Making")
        compose.onNodeWithText("Save").assertIsEnabled()
        compose.onNodeWithText("Slow Lathe").performClick()
        compose.onNodeWithText("Save").assertIsNotEnabled()
    }

    @Test
    fun `moving a show marks where it is, and can take it out`() {
        var picked: String? = "nothing yet"
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                MoveToFolderDialog(listOf("news", "Sea"), "Sea", onPick = { picked = it }, onNew = {}, onDismiss = {})
            }
        }
        compose.onNodeWithText("Sea").assertIsSelected()
        compose.onNodeWithText("No folder").performClick()
        assertNull(picked)
    }
}
