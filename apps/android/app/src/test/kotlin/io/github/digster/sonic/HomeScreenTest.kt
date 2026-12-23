package io.github.digster.sonic

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.performTextInput
import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.components.Formatting
import io.github.digster.sonic.ui.home.HomeScreen
import io.github.digster.sonic.ui.home.HomeUiState
import io.github.digster.sonic.ui.home.groupByShow
import io.github.digster.sonic.ui.library.AddShowState
import io.github.digster.sonic.ui.library.LibraryScreen
import io.github.digster.sonic.ui.show.ShowEpisode
import io.github.digster.sonic.ui.show.ShowScreen
import io.github.digster.sonic.ui.show.ShowUiState
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.time.Instant
import java.time.ZoneOffset
import java.util.Locale

internal val podcast =
    PodcastEntity(
        id = "917393e3-1b1e-5cef-ace4-edaa54e1f810",
        feedUrl = "https://feeds.example.com/harbour.xml",
        title = "Harbour Lights",
        author = "Example Audio",
        description = "<p>Stories from the lighthouses of a coast that <b>does not exist</b>.</p>",
        imageUrl = null,
        link = null,
        language = "en",
        explicit = false,
        type = "episodic",
        subscribedAt = 0,
        changedAt = 0,
    )

internal fun episode(
    guid: String,
    title: String,
) = EpisodeEntity(
    podcastId = podcast.id,
    guid = guid,
    title = title,
    publishedAt = Instant.parse("2026-12-04T05:00:00Z").toEpochMilli(),
    enclosureUrl = "https://media.example.com/$guid.mp3",
    enclosureType = "audio/mpeg",
    enclosureLength = 1,
    durationSec = 2640,
    season = null,
    episode = null,
    episodeType = "full",
    explicit = false,
    link = null,
    imageUrl = null,
    description = null,
    chaptersUrl = null,
    firstSeenAt = 0,
)

/** Compose UI on the JVM through Robolectric. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36]) // the phone's API level
class HomeScreenTest {
    @get:Rule
    val compose = createComposeRule()

    @Test
    fun `home without shows explains how to add one`() {
        compose.setContent {
            SonicTheme(
                dynamicColor = false,
            ) { HomeScreen(HomeUiState(false, emptyList(), emptyList()), onEpisode = {}) }
        }
        compose.onNodeWithText("No shows yet").assertIsDisplayed()
    }

    @Test
    fun `home lists what to continue and what is new`() {
        val row =
            EpisodeRow(
                podcast.id,
                "a",
                "A short history of the paper clip",
                0,
                2640,
                null,
                "Harbour Lights",
                null,
                600,
                false,
            )
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                HomeScreen(
                    HomeUiState(true, listOf(row), groupByShow(listOf(row.copy(positionSec = null)))),
                    onEpisode = {},
                )
            }
        }
        compose.onNodeWithText("Continue listening").assertIsDisplayed()
        compose.onNodeWithText("New from your shows").assertIsDisplayed()
        compose.onNodeWithContentDescription("In progress").assertIsDisplayed()
    }

    @Test
    fun `the add-show dialog follows the typed address`() {
        var followed: String? = null
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                LibraryScreen(
                    podcasts = emptyList(),
                    refreshing = false,
                    addShow = AddShowState(open = true),
                    onRefresh = {},
                    onOpenShow = {},
                    onOpenAddShow = {},
                    onCloseAddShow = {},
                    onSubscribe = { followed = it },
                    onImportOpml = {},
                    playlists = emptyList(),
                    onOpenPlaylist = {},
                    onCreatePlaylist = {},
                    onImportPlaylists = {},
                )
            }
        }
        compose.onNodeWithText("Follow").assertIsNotEnabled()
        compose.onNodeWithText("Feed address").performTextInput("example.com/rss")
        compose.onNodeWithText("Follow").assertIsEnabled().performClick()
        assertEquals("example.com/rss", followed)
    }

    @Test
    fun `a failed follow shows why`() {
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                LibraryScreen(
                    podcasts = listOf(podcast),
                    refreshing = false,
                    addShow = AddShowState(open = true, error = "That page is not a podcast feed."),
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
                )
            }
        }
        compose.onNodeWithText("That page is not a podcast feed.").assertIsDisplayed()
    }

    @Test
    fun `the show page marks each episode's state`() {
        val state =
            ShowUiState(
                podcast,
                listOf(
                    ShowEpisode(episode("a", "Unheard"), EpisodeState.Unplayed),
                    ShowEpisode(episode("b", "Half heard"), EpisodeState.InProgress(1320, 2640)),
                    ShowEpisode(episode("c", "Heard"), EpisodeState.Played),
                ),
            )
        compose.setContent {
            SonicTheme(dynamicColor = false) { ShowScreen(state, onBack = {}, onUnfollow = {}, onEpisode = {}) }
        }
        compose.onNodeWithText("Harbour Lights").assertIsDisplayed()
        compose.onNodeWithContentDescription("Unplayed").assertIsDisplayed()
        compose.onNodeWithContentDescription("In progress").assertIsDisplayed()
        compose.onNodeWithText("22 min left", substring = true).assertIsDisplayed()
        // The last row may sit below the fold: scroll to it as a person would.
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasContentDescription("Played"))
        compose.onNodeWithContentDescription("Played").assertIsDisplayed()
    }

    @Test
    fun `unfollow asks first`() {
        var unfollowed = false
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                ShowScreen(
                    ShowUiState(podcast, emptyList()),
                    onBack = {},
                    onUnfollow = { unfollowed = true },
                    onEpisode = {},
                )
            }
        }
        compose.onNodeWithContentDescription("More").performClick()
        compose.onNodeWithText("Unfollow").performClick()
        compose.onNodeWithText("Stop following Harbour Lights?", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Unfollow").performClick()
        assertEquals(true, unfollowed)
    }

    @Test
    fun `formatting of dates and durations`() {
        val today = Instant.parse("2026-12-19T12:00:00Z")
        assertEquals(
            "4 Dec",
            Formatting.date(Instant.parse("2026-12-04T05:00:00Z").toEpochMilli(), ZoneOffset.UTC, today, Locale.UK),
        )
        assertEquals(
            "4 Dec 2025",
            Formatting.date(Instant.parse("2025-12-04T05:00:00Z").toEpochMilli(), ZoneOffset.UTC, today, Locale.UK),
        )
        assertEquals("44 min", Formatting.duration(2640))
        assertEquals("1 h 5 min", Formatting.duration(3900))
        assertEquals("1 h", Formatting.duration(3600))
        assertEquals(null, Formatting.duration(0))
        assertEquals("22 min left", Formatting.remaining(1320, 2640))
    }

    @Test
    fun `log categories use the shared tag names`() {
        assertEquals(
            listOf("sonic.app", "sonic.sync", "sonic.feed", "sonic.player", "sonic.downloads", "sonic.search"),
            LogCategory.entries.map { it.tag },
        )
    }
}
