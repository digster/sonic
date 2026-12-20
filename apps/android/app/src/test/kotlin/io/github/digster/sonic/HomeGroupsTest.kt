package io.github.digster.sonic

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasScrollAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.ui.home.HomeScreen
import io.github.digster.sonic.ui.home.HomeUiState
import io.github.digster.sonic.ui.home.SHOW_GROUP_EPISODE_LIMIT
import io.github.digster.sonic.ui.home.groupByShow
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Home's "New from your shows": one row per show, opened and closed with a tap. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class HomeGroupsTest {
    @get:Rule
    val compose = createComposeRule()

    private fun row(
        show: String,
        guid: String,
        publishedAt: Long,
        positionSec: Long? = null,
        played: Boolean? = null,
    ) = EpisodeRow(
        podcastId = "id-$show",
        guid = guid,
        title = "Episode $guid",
        publishedAt = publishedAt,
        durationSec = 2640,
        imageUrl = null,
        podcastTitle = show,
        podcastImageUrl = null,
        positionSec = positionSec,
        played = played,
    )

    private fun stateDescription(value: String) =
        SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, value)

    @Test
    fun `grouping keeps each show's newest first and orders shows by their newest episode`() {
        // As the repository gives them: newest first across every show.
        val rows =
            listOf(
                row("Harbour Lights", "h3", 300),
                row("Night Desk", "n2", 250),
                row("Harbour Lights", "h2", 200),
                row("Night Desk", "n1", 150, played = true),
                row("Harbour Lights", "h1", 100, positionSec = 60),
            )
        val groups = groupByShow(rows)
        assertEquals(listOf("Harbour Lights", "Night Desk"), groups.map { it.title })
        assertEquals(listOf("h3", "h2", "h1"), groups[0].episodes.map { it.guid })
        assertEquals(listOf("n2", "n1"), groups[1].episodes.map { it.guid })
        // Started or played episodes are not unplayed.
        assertEquals(2, groups[0].unplayed)
        assertEquals(1, groups[1].unplayed)
        assertEquals(300L, groups[0].latestAt)
        assertEquals(emptyList<Any>(), groupByShow(emptyList()))
    }

    @Test
    fun `a show's episodes stay hidden until its row is tapped, and hide again on a second tap`() {
        val groups =
            groupByShow(
                listOf(
                    row("Harbour Lights", "h2", 200),
                    row("Night Desk", "n1", 150),
                    row("Night Desk", "n0", 120),
                    row("Harbour Lights", "h1", 100, played = true),
                ),
            )
        var expanded by mutableStateOf(emptySet<String>())
        var openedShow: String? = null
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                HomeScreen(
                    HomeUiState(true, emptyList(), groups),
                    onEpisode = {},
                    expandedShows = expanded,
                    onToggleShow = { expanded = if (it in expanded) expanded - it else expanded + it },
                    onOpenShow = { openedShow = it },
                )
            }
        }
        // Closed: one row per show, with how many are unplayed, and no episodes.
        compose.onNodeWithText("Harbour Lights").assert(stateDescription("Collapsed"))
        compose.onNodeWithText("1 unplayed", substring = true).assertIsDisplayed()
        compose.onNodeWithText("2 unplayed", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Episode h2").assertDoesNotExist()
        compose.onNodeWithText("Episode n1").assertDoesNotExist()

        compose.onNodeWithText("Harbour Lights").performClick()
        compose.onNodeWithText("Harbour Lights").assert(stateDescription("Expanded"))
        compose.onNodeWithText("Episode h2").assertIsDisplayed()
        compose.onNodeWithText("Episode h1").assertIsDisplayed()
        compose.onNodeWithText("Episode n1").assertDoesNotExist() // the other show stays closed

        compose.onNodeWithText("All episodes").performClick()
        assertEquals("id-Harbour Lights", openedShow)

        compose.onNodeWithText("Harbour Lights").performClick()
        compose.onNodeWithText("Episode h2").assertDoesNotExist()
        compose.onNodeWithText("All episodes").assertDoesNotExist()
    }

    @Test
    fun `an open group shows its newest episodes and leads to the rest`() {
        val many = (1..SHOW_GROUP_EPISODE_LIMIT + 2).map { row("Daily Brief", "d$it", 1_000L - it) }
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                HomeScreen(
                    HomeUiState(true, emptyList(), groupByShow(many)),
                    onEpisode = {},
                    expandedShows = setOf("id-Daily Brief"),
                )
            }
        }
        compose.onNode(hasScrollAction()).performScrollToNode(hasText("All episodes"))
        compose.onNodeWithText("Episode d$SHOW_GROUP_EPISODE_LIMIT").assertExists()
        compose.onNodeWithText("Episode d${SHOW_GROUP_EPISODE_LIMIT + 1}").assertDoesNotExist()
    }

    @Test
    fun `with nothing recent, Home says so under the heading`() {
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                HomeScreen(HomeUiState(true, emptyList(), emptyList()), onEpisode = {})
            }
        }
        compose.onNodeWithText("New from your shows").assertIsDisplayed()
        compose.onNodeWithText("Nothing new from your shows in the last 30 days.").assertIsDisplayed()
    }
}
