package io.github.digster.sonic

import androidx.activity.OnBackPressedDispatcher
import androidx.activity.compose.LocalOnBackPressedDispatcherOwner
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.TouchInjectionScope
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performScrollToIndex
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.data.db.PlaylistSummary
import io.github.digster.sonic.core.model.EpisodeFacts
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.library.AddShowState
import io.github.digster.sonic.ui.library.LibraryScreen
import io.github.digster.sonic.ui.show.ShowEpisode
import io.github.digster.sonic.ui.show.ShowScreen
import io.github.digster.sonic.ui.show.ShowUiState
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The search field that waits above Library's and a show's lists, and what it finds. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class PullDownSearchTest {
    @get:Rule
    val compose = createComposeRule()

    private var refreshes = 0
    private var directorySearch: String? = null
    private lateinit var back: OnBackPressedDispatcher

    private val shows =
        (1..60).map { podcast.copy(id = "show-$it", title = "Show number $it", author = "Example Audio") } +
            podcast.copy(id = "acquired", title = "Acquired", author = "Ben Gilbert and David Rosenthal")
    private val saved =
        listOf(
            EpisodeRow(podcast.id, "a", "The Caf\u00e9 at the End", 0, 60, null, "Harbour Lights", null, null, false),
            EpisodeRow(podcast.id, "b", "Tides", 0, 60, null, "Harbour Lights", null, null, false),
        )
    private val playlists = listOf(PlaylistSummary("p", "Acquired favourites", null, 3))

    private fun library() {
        compose.setContent {
            back = checkNotNull(LocalOnBackPressedDispatcherOwner.current).onBackPressedDispatcher
            SonicTheme(dynamicColor = false) {
                LibraryScreen(
                    podcasts = shows,
                    refreshing = false,
                    addShow = AddShowState(),
                    onRefresh = { refreshes++ },
                    onOpenShow = {},
                    onOpenAddShow = {},
                    onCloseAddShow = {},
                    onSubscribe = {},
                    onImportOpml = {},
                    playlists = playlists,
                    onOpenPlaylist = {},
                    onCreatePlaylist = {},
                    onImportPlaylists = {},
                    saved = saved,
                    onSearchDirectory = { directorySearch = it },
                )
            }
        }
    }

    private val list: SemanticsNodeInteraction get() = compose.onNode(hasScrollToIndexAction())
    private val field: SemanticsNodeInteraction get() = compose.onNode(hasSetTextAction())

    /** A slow drag of [dp] down (up when negative), held still at its end so it ends without a fling. */
    private fun drag(dp: Int) =
        list.performTouchInput {
            val start = Offset(centerX, if (dp > 0) height * 0.2f else height * 0.8f)
            down(start)
            // Past the touch slop first, which the list keeps for itself.
            moveBy(Offset(0f, if (dp > 0) viewConfiguration.touchSlop else -viewConfiguration.touchSlop))
            steps(dp)
            advanceEventTime(200)
            move()
            up()
        }

    private fun TouchInjectionScope.steps(dp: Int) = repeat(20) { moveBy(Offset(0f, dp.dp.toPx() / 20)) }

    @Test
    fun `a pull brings the search field out without checking for episodes`() {
        library()
        field.assertDoesNotExist()
        drag(90)
        compose.waitForIdle()
        field.assertIsDisplayed().assertIsNotFocused()
        assertEquals(0, refreshes)
    }

    @Test
    fun `a long pull goes on to check for new episodes`() {
        library()
        drag(330)
        compose.waitForIdle()
        field.assertIsDisplayed()
        assertEquals(1, refreshes)
    }

    @Test
    fun `half a pull goes back, and most of one comes all the way`() {
        library()
        drag(25)
        compose.waitForIdle()
        field.assertDoesNotExist()
        drag(55)
        compose.waitForIdle()
        val settled = field.fetchSemanticsNode().boundsInRoot
        drag(90) // there is no more of it to bring out
        compose.waitForIdle()
        assertEquals(field.fetchSemanticsNode().boundsInRoot, settled)
    }

    @Test
    fun `scrolling back up from further down does not bring it out until the top`() {
        library()
        list.performScrollToIndex(40)
        drag(200)
        compose.waitForIdle()
        field.assertDoesNotExist()
    }

    @Test
    fun `scrolling on puts an empty field away, and leaves one in use`() {
        library()
        drag(90)
        field.assertIsDisplayed()
        drag(-200)
        compose.waitForIdle()
        field.assertDoesNotExist()

        compose.onNodeWithContentDescription("Search your library").performClick()
        field.assertIsFocused().performTextInput("show")
        drag(-200)
        compose.waitForIdle()
        field.assertIsDisplayed()
    }

    @Test
    fun `typing narrows every tab, and the tabs say by how much`() {
        library()
        compose.onNodeWithContentDescription("Search your library").performClick()
        field.performTextInput("acquired")
        compose.onNodeWithText("Shows · 1").assertIsDisplayed()
        compose.onNodeWithText("Saved · 0").assertIsDisplayed()
        compose.onNodeWithText("Acquired").assertIsDisplayed()
        compose.onNodeWithText("Show number 1").assertDoesNotExist()

        compose.onNodeWithText("Playlists · 1").performClick()
        compose.onNodeWithText("Acquired favourites").assertIsDisplayed()
        compose.onNodeWithText("Saved · 0").performClick()
        compose.onNodeWithText("Nothing matches “acquired”").assertIsDisplayed()

        compose.onNodeWithContentDescription("Clear").performClick()
        field.performTextInput("cafe harbour")
        compose.onNodeWithText("The Caf\u00e9 at the End").assertIsDisplayed()
        compose.onNodeWithText("Tides").assertDoesNotExist()
    }

    @Test
    fun `a show is found by who makes it`() {
        library()
        compose.onNodeWithContentDescription("Search your library").performClick()
        field.performTextInput("rosenthal")
        compose.onNodeWithText("Acquired").assertIsDisplayed()
    }

    @Test
    fun `a name the library does not have can be looked for among new shows`() {
        library()
        compose.onNodeWithContentDescription("Search your library").performClick()
        field.performTextInput(" econtalk ")
        compose.onNodeWithText("Find new shows for “econtalk”").performClick()
        assertEquals("econtalk", directorySearch)
    }

    @Test
    fun `Back leaves the search before it leaves the page`() {
        library()
        assertFalse(back.hasEnabledCallbacks())
        compose.onNodeWithContentDescription("Search your library").performClick()
        field.performTextInput("acquired")
        assertTrue(back.hasEnabledCallbacks())
        compose.runOnUiThread { back.onBackPressed() }
        compose.waitForIdle()
        field.assertDoesNotExist()
        compose.onNodeWithText("Shows").assertIsDisplayed()
        assertFalse(back.hasEnabledCallbacks())
    }

    @Test
    fun `the cross empties the field, then puts it away`() {
        library()
        compose.onNodeWithContentDescription("Search your library").performClick()
        field.performTextInput("acquired")
        compose.onNodeWithContentDescription("Clear").performClick()
        field.assertIsDisplayed()
        compose.onNodeWithText("Shows").assertIsDisplayed()
        compose.onNodeWithContentDescription("Close search").performClick()
        compose.waitForIdle()
        field.assertDoesNotExist()
    }

    @Test
    fun `a show's episodes are searched by title, with its header out of the way`() {
        val episodes =
            listOf("Copper", "Tin", "Tin and copper").mapIndexed { index, title ->
                ShowEpisode(episode("e$index", title), EpisodeState.Unplayed)
            }
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                ShowScreen(ShowUiState(podcast, episodes), onBack = {}, onUnfollow = {}, onEpisode = {})
            }
        }
        drag(90)
        field.assertIsDisplayed()
        compose.onNodeWithText("Example Audio").assertIsDisplayed()
        field.performTextInput("copper")
        compose.onNodeWithText("2 episodes").assertIsDisplayed()
        compose.onNodeWithText("Example Audio").assertDoesNotExist()
        compose.onNodeWithText("Tin").assertDoesNotExist()
        compose.onNodeWithText("Tin and copper").assertIsDisplayed()
        field.performTextInput(" zinc")
        compose.onNodeWithText("Nothing matches", substring = true).assertIsDisplayed()
        compose.onAllNodes(hasScrollToIndexAction()).assertCountEquals(0)
    }

    @Test
    fun `chips narrow a show's episodes, with the page around them`() {
        val episodes =
            listOf(
                ShowEpisode(episode("a", "Copper"), EpisodeState.Unplayed, EpisodeFacts(saved = true)),
                ShowEpisode(episode("b", "Tin"), EpisodeState.Unplayed),
                ShowEpisode(episode("c", "Zinc"), EpisodeState.Played, EpisodeFacts(played = true, saved = true)),
            )
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                ShowScreen(ShowUiState(podcast, episodes), onBack = {}, onUnfollow = {}, onEpisode = {})
            }
        }
        compose.onNodeWithText("Unplayed").performClick()
        compose.onNodeWithText("Zinc").assertDoesNotExist()
        compose.onNodeWithText("Saved").performScrollTo().performClick()
        compose.onNodeWithText("1 episode").assertIsDisplayed()
        compose.onNodeWithText("Tin").assertDoesNotExist()
        compose.onNodeWithText("Example Audio").assertIsDisplayed()
        compose.onNodeWithText("Downloaded").performClick()
        compose.onNodeWithText("No episode passes these filters").assertIsDisplayed()
        compose.onNodeWithText("Downloaded").performClick()
        compose.onNodeWithText("Copper").assertIsDisplayed()
    }

    @Test
    fun `leaving a search finds the show's page as it was`() {
        val episodes = (1..40).map { ShowEpisode(episode("e$it", "Number $it"), EpisodeState.Unplayed) }
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                ShowScreen(ShowUiState(podcast, episodes), onBack = {}, onUnfollow = {}, onEpisode = {})
            }
        }
        compose.onNodeWithContentDescription("Search episodes").performClick()
        field.performTextInput("number 4")
        compose.onNodeWithText("Number 40").assertExists()
        compose.onNodeWithContentDescription("Clear").performClick()
        compose.onNodeWithContentDescription("Close search").performClick()
        compose.waitForIdle()
        compose.onNodeWithText("Example Audio").assertIsDisplayed() // the header, at the top
        compose.onNodeWithText("Number 1").assertIsDisplayed()
    }
}
