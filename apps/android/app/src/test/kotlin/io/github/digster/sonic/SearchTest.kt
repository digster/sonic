package io.github.digster.sonic

import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextInput
import io.github.digster.sonic.core.data.FeedPreview
import io.github.digster.sonic.core.data.PreviewEpisode
import io.github.digster.sonic.core.data.PreviewResult
import io.github.digster.sonic.core.data.SubscribeResult
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.directory.DirectoryException
import io.github.digster.sonic.core.directory.DirectoryShow
import io.github.digster.sonic.core.directory.SearchInput
import io.github.digster.sonic.core.directory.SearchOutcome
import io.github.digster.sonic.core.directory.SpotifyShowName
import io.github.digster.sonic.search.FollowedShows
import io.github.digster.sonic.search.ShowSearch
import io.github.digster.sonic.ui.search.PreviewRequest
import io.github.digster.sonic.ui.search.SearchActions
import io.github.digster.sonic.ui.search.SearchPhase
import io.github.digster.sonic.ui.search.SearchScreen
import io.github.digster.sonic.ui.search.SearchUiState
import io.github.digster.sonic.ui.search.SearchViewModel
import io.github.digster.sonic.ui.search.ShowPreviewViewModel
import io.github.digster.sonic.ui.theme.SonicTheme
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

private fun show(
    id: Long,
    title: String,
) = DirectoryShow(
    id,
    "https://feeds.example.com/$id.xml",
    title,
    author = "Wren Audio",
    episodeCount = 42,
    genre = "History",
)

private fun podcast(
    id: String,
    feedUrl: String,
) = PodcastEntity(
    id = id,
    feedUrl = feedUrl,
    title = id,
    author = null,
    description = null,
    imageUrl = null,
    link = null,
    language = null,
    explicit = null,
    type = null,
    subscribedAt = 0,
    changedAt = 0,
)

/** Search's view models and state, on virtual time. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class SearchModelTest {
    private val dispatcher = StandardTestDispatcher()
    private val library = MutableStateFlow<List<PodcastEntity>>(emptyList())

    @Before
    fun setUp() = Dispatchers.setMain(dispatcher)

    @After
    fun tearDown() = Dispatchers.resetMain()

    private fun search(
        scope: CoroutineScope,
        subscribe: suspend (String) -> SubscribeResult = { SubscribeResult.Subscribed("id-$it", null) },
        find: suspend (SearchInput) -> SearchOutcome,
    ) = ShowSearch(find, subscribe, library, scope)

    private fun TestScope.watch(viewModel: SearchViewModel) = backgroundScope.launch { viewModel.state.collect {} }

    @Test
    fun `typing searches once, for the text it settles on`() =
        runTest(dispatcher) {
            val asked = mutableListOf<SearchInput>()
            val viewModel =
                SearchViewModel(
                    search(backgroundScope) {
                        asked += it
                        SearchOutcome.Shows(listOf(show(1, "Copper Hour")), SearchOutcome.Origin.Search("cop"))
                    },
                )
            watch(viewModel)
            viewModel.query("c")
            viewModel.query("co")
            viewModel.query("cop")
            runCurrent()
            assertEquals(SearchPhase.Searching, viewModel.state.value.phase)
            advanceTimeBy(349)
            runCurrent()
            assertTrue(asked.isEmpty())
            advanceUntilIdle()
            assertEquals(listOf<SearchInput>(SearchInput.Terms("cop")), asked)
            assertTrue(viewModel.state.value.phase is SearchPhase.Found)
        }

    @Test
    fun `the search key searches at once, and a tab opened with text searches at once`() =
        runTest(dispatcher) {
            val asked = mutableListOf<SearchInput>()
            val finder =
                search(backgroundScope) {
                    asked += it
                    SearchOutcome.Nothing
                }
            val viewModel = SearchViewModel(finder)
            watch(viewModel)
            viewModel.query("copper")
            viewModel.submit()
            runCurrent()
            assertEquals(listOf<SearchInput>(SearchInput.Terms("copper")), asked)

            val reopened = SearchViewModel(finder, initialText = "paper rockets")
            watch(reopened)
            runCurrent()
            assertEquals(SearchInput.Terms("paper rockets"), asked.last())
        }

    @Test
    fun `an answer a newer search overtook is never shown, and the last answer stays up meanwhile`() =
        runTest(dispatcher) {
            val viewModel =
                SearchViewModel(
                    search(backgroundScope) { input ->
                        if (input == SearchInput.Terms("slow")) delay(1_000)
                        SearchOutcome.Shows(
                            listOf(show(1, (input as SearchInput.Terms).text)),
                            SearchOutcome.Origin.Search(input.text),
                        )
                    },
                )
            watch(viewModel)
            viewModel.query("first")
            advanceUntilIdle()
            val first = viewModel.state.value.phase
            viewModel.query("slow")
            advanceTimeBy(400)
            runCurrent()
            assertEquals(first, viewModel.state.value.phase) // still shown while "slow" is asked
            assertTrue(viewModel.state.value.refreshing)
            viewModel.query("fast")
            advanceUntilIdle()
            val found = viewModel.state.value.phase as SearchPhase.Found
            assertEquals("fast", ((found.outcome as SearchOutcome.Shows).shows.single().title))
            assertTrue(!viewModel.state.value.refreshing)
        }

    @Test
    fun `a failure says why, Try again asks again, and emptying the field goes back to the hint`() =
        runTest(dispatcher) {
            var attempts = 0
            val viewModel =
                SearchViewModel(
                    search(backgroundScope) {
                        if (++attempts ==
                            1
                        ) {
                            throw DirectoryException(DirectoryException.Kind.OFFLINE, "You’re offline.")
                        }
                        SearchOutcome.Nothing
                    },
                )
            watch(viewModel)
            viewModel.query("copper")
            advanceUntilIdle()
            assertEquals(SearchPhase.Failed("You’re offline."), viewModel.state.value.phase)
            viewModel.retry()
            advanceUntilIdle()
            assertEquals(SearchPhase.Found(SearchOutcome.Nothing), viewModel.state.value.phase)
            viewModel.query(" \u00A0 ")
            advanceUntilIdle()
            assertEquals(SearchPhase.Idle, viewModel.state.value.phase)
        }

    @Test
    fun `following records the show, ignores a second tap, and reports a failure`() =
        runTest(dispatcher) {
            val failures = mutableListOf<String>()
            val subscribed = mutableListOf<String>()
            // Following runs in the app's scope; here the test's own, which advanceUntilIdle runs
            // (it leaves backgroundScope's work alone).
            val finder =
                search(this, subscribe = { url ->
                    subscribed += url
                    delay(100)
                    if ("missing" in url) {
                        SubscribeResult.Failed("Could not download the feed")
                    } else {
                        library.value = listOf(podcast("id-1", url))
                        SubscribeResult.Subscribed("id-1", null)
                    }
                }) { SearchOutcome.Nothing }
            backgroundScope.launch { finder.failures.collect { failures += it } }
            val viewModel = SearchViewModel(finder)
            watch(viewModel)
            viewModel.follow("https://feeds.example.com/1.xml")
            viewModel.follow("https://feeds.example.com/1.xml")
            runCurrent()
            assertEquals(setOf("https://feeds.example.com/1.xml"), viewModel.state.value.following)
            advanceUntilIdle()
            assertEquals(1, subscribed.size)
            assertEquals(
                "id-1",
                viewModel.state.value.followed
                    .podcastId("https://feeds.example.com/1.xml"),
            )
            assertTrue(
                viewModel.state.value.following
                    .isEmpty(),
            )
            viewModel.follow("https://feeds.example.com/missing.xml")
            advanceUntilIdle()
            assertEquals(listOf("Could not download the feed"), failures)
        }

    @Test
    fun `followed results by the library's address, or by search's record while the show is followed`() {
        val followed =
            FollowedShows(
                listOf("https://a.example.com/feed" to "A", "https://moved.example.com/feed" to "B"),
                mapOf("https://old.example.com/feed" to "B", "https://gone.example.com/feed" to "C"),
            )
        assertEquals("A", followed.podcastId("https://a.example.com/feed"))
        assertEquals("B", followed.podcastId("https://old.example.com/feed")) // moved since
        assertNull(followed.podcastId("https://gone.example.com/feed")) // unfollowed since
        assertNull(followed.podcastId("https://other.example.com/feed"))
    }

    @Test
    fun `a preview reads the feed, and counts as followed by the feed's own id`() =
        runTest(dispatcher) {
            val preview =
                FeedPreview(
                    "id-copper",
                    "https://new.example.com/feed",
                    "Copper Hour",
                    null,
                    null,
                    null,
                    null,
                    listOf(PreviewEpisode("a", "One", null, null)),
                )
            val viewModel =
                ShowPreviewViewModel(
                    PreviewRequest("https://old.example.com/feed"),
                    { PreviewResult.Preview(preview) },
                    search(backgroundScope) { SearchOutcome.Nothing },
                )
            backgroundScope.launch { viewModel.state.collect {} }
            advanceUntilIdle()
            assertEquals(PreviewResult.Preview(preview), viewModel.state.value.result)
            assertNull(viewModel.state.value.followedId)
            // Followed elsewhere, at the feed's new address: the preview knows by its id.
            library.value = listOf(podcast("id-copper", "https://new.example.com/feed"))
            advanceUntilIdle()
            assertEquals("id-copper", viewModel.state.value.followedId)
        }
}

/** The Search tab's screen, rendered. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class SearchScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private class Recorder : SearchActions {
        val calls = mutableListOf<String>()

        override fun query(text: String) {
            calls += "query:$text"
        }

        override fun submit() {
            calls += "submit"
        }

        override fun retry() {
            calls += "retry"
        }

        override fun follow(feedUrl: String) {
            calls += "follow:$feedUrl"
        }

        override fun open(show: DirectoryShow) {
            calls += "open:${show.id}"
        }

        override fun preview(feedUrl: String) {
            calls += "preview:$feedUrl"
        }

        override fun openShow(podcastId: String) {
            calls += "show:$podcastId"
        }
    }

    private fun render(
        state: SearchUiState,
        text: String = "copper",
    ): Recorder {
        val recorder = Recorder()
        compose.setContent { SonicTheme { SearchScreen(text, state, recorder) } }
        return recorder
    }

    @Test
    fun `an empty field shows how to search, and typing and the search key reach the app`() {
        val recorder = render(SearchUiState(), text = "")
        compose.onNodeWithText("Search for shows").assertIsDisplayed()
        compose.onNode(hasSetTextAction()).performTextInput("up first")
        compose.onNode(hasSetTextAction()).performImeAction()
        assertEquals(listOf("query:up first", "submit"), recorder.calls)
    }

    @Test
    fun `results list each show with Follow, and Following once it is in the library`() {
        val state =
            SearchUiState(
                phase =
                    SearchPhase.Found(
                        SearchOutcome.Shows(
                            listOf(show(1, "Copper Hour"), show(2, "Paper Rockets")),
                            SearchOutcome.Origin.Search("p"),
                        ),
                    ),
                followed = FollowedShows(listOf("https://feeds.example.com/2.xml" to "id-2")),
            )
        val recorder = render(state)
        compose.onNodeWithText("Copper Hour").assertIsDisplayed()
        compose.onAllNodesWithText("History · 42 episodes").assertCountEquals(2)
        compose.onNodeWithText("Following").assertIsDisplayed()
        compose.onNodeWithText("Follow").performClick()
        compose.onNodeWithText("Paper Rockets").performClick()
        assertEquals(listOf("follow:https://feeds.example.com/1.xml", "open:2"), recorder.calls)
    }

    @Test
    fun `a Spotify link's results say where they came from`() {
        val name = SpotifyShowName("Copper Hour", "Wren Audio")
        render(
            SearchUiState(
                phase =
                    SearchPhase.Found(
                        SearchOutcome.Shows(listOf(show(1, "Copper Hour")), SearchOutcome.Origin.Spotify(name)),
                    ),
            ),
        )
        compose
            .onNodeWithText(
                "Spotify doesn't share feeds, so these are the directory's shows named “Copper Hour”. On Spotify it's by Wren Audio.",
            ).assertIsDisplayed()
    }

    @Test
    fun `a feed address can be previewed or followed`() {
        val recorder = render(SearchUiState(phase = SearchPhase.Found(SearchOutcome.Feed("https://example.com/rss"))))
        compose.onNodeWithText("https://example.com/rss").assertIsDisplayed()
        compose.onNodeWithText("Preview").performClick()
        compose.onNodeWithText("Follow").performClick()
        assertEquals(listOf("preview:https://example.com/rss", "follow:https://example.com/rss"), recorder.calls)
    }

    @Test
    fun `a failure offers Try again, and a link Sonic cannot use says why`() {
        val recorder = render(SearchUiState(phase = SearchPhase.Failed("You’re offline. Search needs the internet.")))
        compose.onNodeWithText("You’re offline. Search needs the internet.").assertIsDisplayed()
        compose.onNodeWithText("Try again").performClick()
        assertEquals(listOf("retry"), recorder.calls)
    }

    @Test
    fun `no results say so`() {
        render(
            SearchUiState(
                phase = SearchPhase.Found(SearchOutcome.Shows(emptyList(), SearchOutcome.Origin.Search("zzqq"))),
            ),
        )
        compose.onNodeWithText("No shows match “zzqq”").assertIsDisplayed()
    }
}
