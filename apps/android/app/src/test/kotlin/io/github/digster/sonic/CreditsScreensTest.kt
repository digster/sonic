package io.github.digster.sonic

import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.platform.UriHandler
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import io.github.digster.sonic.core.data.FeedPreview
import io.github.digster.sonic.core.data.PreviewResult
import io.github.digster.sonic.core.directory.DirectoryShow
import io.github.digster.sonic.core.feed.Funding
import io.github.digster.sonic.core.feed.Person
import io.github.digster.sonic.core.feed.Recommendation
import io.github.digster.sonic.search.FollowedShows
import io.github.digster.sonic.ui.components.PeopleRow
import io.github.digster.sonic.ui.components.SupportButton
import io.github.digster.sonic.ui.show.RecommendedScreen
import io.github.digster.sonic.ui.show.RecommendedViewModel
import io.github.digster.sonic.ui.theme.SonicTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** People, support links and recommended shows on screen. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class CreditsScreensTest {
    @get:Rule
    val compose = createComposeRule()

    private val opened = mutableListOf<String>()
    private val links =
        object : UriHandler {
            override fun openUri(uri: String) {
                opened += uri
            }
        }

    @Test
    fun `a person's page opens, and one way of support does at once, several from a menu`() {
        var funding by mutableStateOf(listOf(Funding("https://a.example.com", "Join us")))
        compose.setContent {
            CompositionLocalProvider(LocalUriHandler provides links) {
                SonicTheme(dynamicColor = false) {
                    Column {
                        PeopleRow(
                            listOf(
                                Person("Ada", "host", "https://ada.example.com", null),
                                Person("Ben", "audio editor", null, null),
                            ),
                        )
                        SupportButton(funding)
                    }
                }
            }
        }
        compose.onNodeWithText("Audio editor").assertIsDisplayed()
        compose.onNodeWithText("Ben").performClick()
        compose.onNodeWithText("Ada").performClick()
        compose.onNodeWithText("Support the show").performClick()
        funding = funding + Funding("https://b.example.com", null)
        compose.onNodeWithText("Support the show").performClick()
        compose.onNodeWithText("https://b.example.com").performClick()
        assertEquals(listOf("https://ada.example.com", "https://a.example.com", "https://b.example.com"), opened)
    }

    @Test
    fun `recommended shows are asked for their names, and open and can be followed`() {
        val calls = mutableListOf<String>()
        val shows =
            listOf(Recommendation("https://a.example.com/", null), Recommendation("https://b.example.com/", "Tin"))
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                RecommendedScreen(
                    shows,
                    known = mapOf(shows[0].feedUrl to DirectoryShow(0, shows[0].feedUrl, "Copper", "Wren Audio")),
                    followed = FollowedShows(listOf(shows[1].feedUrl to "tin")),
                    following = emptySet(),
                    onName = { calls += "name ${it.feedUrl}" },
                    onOpen = { calls += "open ${it.title}" },
                    onFollow = { calls += "follow $it" },
                    onBack = {},
                )
            }
        }
        compose.onNodeWithText("Wren Audio").assertIsDisplayed()
        compose.onNodeWithText("Following").assertIsDisplayed()
        compose.onNodeWithText("Tin").performClick()
        compose.onNodeWithText("Follow").performClick()
        assertEquals(shows.map { "name ${it.feedUrl}" } + listOf("open Tin", "follow https://a.example.com/"), calls)
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `each show is asked for once, and one whose feed cannot be read keeps what is known`() {
        Dispatchers.setMain(UnconfinedTestDispatcher())
        try {
            val asked = mutableListOf<String>()
            val viewModel =
                RecommendedViewModel { url ->
                    asked += url
                    if (url == "a") {
                        PreviewResult.Preview(FeedPreview("id", url, "Copper", "Wren", null, "art", null, emptyList()))
                    } else {
                        PreviewResult.Failed("gone")
                    }
                }
            repeat(2) { listOf("a", "b").forEach { viewModel.name(Recommendation(it, null)) } }
            assertEquals(listOf("a", "b"), asked)
            assertEquals(mapOf("a" to DirectoryShow(0, "a", "Copper", "Wren", "art")), viewModel.known.value)
        } finally {
            Dispatchers.resetMain()
        }
    }
}
