package io.github.digster.sonic

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.TextLinkStyles
import androidx.lifecycle.viewModelScope
import io.github.digster.sonic.core.data.BookmarkRepository
import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.DigestRepository
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.SavedRepository
import io.github.digster.sonic.core.data.chapters.ChaptersRepository
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.data.db.PlaylistEntity
import io.github.digster.sonic.core.data.db.PlaylistItemEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.download.DownloadRepository
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.model.EpisodeDigest
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.bookmarks.BookmarkDraft
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.episode.EpisodeActions
import io.github.digster.sonic.ui.episode.EpisodeScreen
import io.github.digster.sonic.ui.episode.EpisodeUiState
import io.github.digster.sonic.ui.episode.EpisodeViewModel
import io.github.digster.sonic.ui.episode.ShowNotes
import io.github.digster.sonic.ui.home.HomeScreen
import io.github.digster.sonic.ui.home.HomeUiState
import io.github.digster.sonic.ui.home.groupByShow
import io.github.digster.sonic.ui.library.AddShowState
import io.github.digster.sonic.ui.library.LibraryScreen
import io.github.digster.sonic.ui.theme.SonicTheme
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.setMain
import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** The Episode screen, its show notes and state, and the rows that lead to it. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class EpisodeScreenTest {
    @get:Rule
    val compose = createComposeRule()

    @get:Rule
    val folder = TemporaryFolder()

    private val ref = EpisodeRef(podcast.id, "a")

    private fun state(
        episodeState: EpisodeState = EpisodeState.Unplayed,
        notes: String? = "<p>Chapters: (12:34) the harbour; read more at https://example.com/notes.</p>",
        playable: Boolean = true,
        saved: Boolean = false,
    ) = EpisodeUiState(
        ref = ref,
        title = "A short history of the paper clip",
        podcastTitle = "Harbour Lights",
        followed = true,
        imageUrl = null,
        publishedAt = null,
        durationSec = 2640,
        numbering = "S2 · E5",
        notes = notes,
        link = null,
        state = episodeState,
        saved = saved,
        download = null,
        playable = playable,
    )

    private class Recorder : EpisodeActions {
        override fun setSkipRules(rules: List<String>) {
            calls += "skip:${rules.joinToString("+")}"
        }

        val calls = mutableListOf<String>()

        override fun play(startAtMs: Long?) {
            calls += "play ${startAtMs ?: "-"}"
        }

        override fun pause() {
            calls += "pause"
        }

        override fun setSaved(saved: Boolean) {
            calls += "saved=$saved"
        }

        override fun download() {
            calls += "download"
        }

        override fun removeDownload() {
            calls += "remove"
        }

        override fun playNext() {
            calls += "next"
        }

        override fun openShow() {
            calls += "show"
        }

        override fun openTranscript() {
            calls += "transcript"
        }

        override fun more() {
            calls += "more"
        }

        override fun play(
            ref: EpisodeRef,
            positionSec: Long,
        ) {
            calls += "bookmark $positionSec"
        }

        override fun edit(bookmark: BookmarkDraft) {
            calls += "edit ${bookmark.id}"
        }
    }

    private fun show(
        state: EpisodeUiState,
        playing: Boolean = false,
    ): Recorder {
        val actions = Recorder()
        compose.setContent { SonicTheme(dynamicColor = false) { EpisodeScreen(state, playing, actions, onBack = {}) } }
        return actions
    }

    @Test
    fun `a summary says what is in the episode, more of it on a tap, and that the Mac made it`() {
        val digest =
            EpisodeDigest(
                2_640_000,
                "How a bent wire became the paper clip.",
                listOf("The shape was never patented."),
                ads = listOf(EpisodeDigest.Ad(0, 30_000), EpisodeDigest.Ad(60_000, 90_000)),
            )
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                EpisodeScreen(state().copy(digest = digest), playing = false, Recorder(), onBack = {})
            }
        }
        compose.onNodeWithText("How a bent wire became the paper clip.").assertIsDisplayed()
        compose.onNodeWithText("Made on your Mac, and sometimes wrong. 2 ad breaks found.").assertIsDisplayed()
        compose.onNodeWithText("The shape was never patented.").assertDoesNotExist()
        compose.onNodeWithText("Show more").performClick()
        compose.onNodeWithText("The shape was never patented.").assertIsDisplayed()
    }

    @Test
    fun `the page shows the episode and its actions`() {
        val actions = show(state())
        compose.onNodeWithText("A short history of the paper clip").assertIsDisplayed()
        compose.onNodeWithText("44 min · S2 · E5", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Play").performClick()
        compose.onNodeWithContentDescription("Save").performClick()
        compose.onNodeWithContentDescription("Download").performClick()
        compose.onNodeWithContentDescription("Play next").performClick()
        compose.onNodeWithText("Harbour Lights").performClick()
        assertEquals(listOf("play -", "saved=true", "download", "next", "show"), actions.calls)
    }

    @Test
    fun `the main button follows where the episode stands`() {
        show(state(episodeState = EpisodeState.InProgress(600, 2640)))
        compose.onNodeWithText("Resume").assertIsDisplayed()
        compose.onNodeWithText("34 min left").assertIsDisplayed()
    }

    @Test
    fun `while it plays the main button pauses`() {
        val actions = show(state(), playing = true)
        compose.onNodeWithText("Pause").performClick()
        assertEquals(listOf("pause"), actions.calls)
    }

    @Test
    fun `a played episode offers to play again, and a saved one to be unsaved`() {
        show(state(episodeState = EpisodeState.Played, saved = true))
        compose.onNodeWithText("Play again").assertIsDisplayed()
        compose.onNodeWithContentDescription("Remove from saved").assertIsDisplayed()
    }

    @Test
    fun `without known audio the episode cannot play`() {
        show(state(playable = false))
        compose.onNodeWithText("Play").assertIsNotEnabled()
    }

    @Test
    fun `missing show notes say so`() {
        show(state(notes = null))
        compose.onNodeWithText("No show notes.").assertIsDisplayed()
    }

    // Show notes, read as the screen would

    private val styles = TextLinkStyles()

    private fun links(
        notes: String,
        durationSec: Long? = 3600,
        tapped: MutableList<Long> = mutableListOf(),
    ): List<Pair<String, String>> {
        val text = ShowNotes.format(notes, durationSec, styles) { tapped += it }
        return text.getLinkAnnotations(0, text.length).map { range ->
            val target =
                when (val link = range.item) {
                    is LinkAnnotation.Url -> link.url
                    is LinkAnnotation.Clickable -> link.tag
                    else -> error("unexpected link $link")
                }
            text.text.substring(range.start, range.end) to target
        }
    }

    @Test
    fun `web links are kept and others are dropped`() {
        val found =
            links(
                """<p><a href="https://example.com/a">site</a> <a href="javascript:alert(1)">bad</a>""" +
                    """ <a href="mailto:hi@example.com">mail</a> <a href="intent://x#Intent;end">app</a></p>""",
            )
        assertEquals(listOf("site" to "https://example.com/a", "mail" to "mailto:hi@example.com"), found)
    }

    @Test
    fun `bare addresses become links without their trailing punctuation`() {
        assertEquals(
            listOf("https://example.com/notes" to "https://example.com/notes"),
            links("Read more at https://example.com/notes."),
        )
    }

    @Test
    fun `timestamps play from their second, clock times and impossible ones do not`() {
        val tapped = mutableListOf<Long>()
        val found =
            links(
                "Intro 0:45, interview (12:34), wrap 1:02:03.\nRecorded 10:30 am; also 9:75 and 50:00.",
                durationSec = 2 * 3600,
                tapped = tapped,
            )
        assertEquals(
            listOf("0:45" to "t=45", "12:34" to "t=754", "1:02:03" to "t=3723", "50:00" to "t=3000"),
            found,
        )
    }

    @Test
    fun `timestamps past the end of the episode are left as text`() {
        assertEquals(listOf("5:00" to "t=300"), links("5:00 and 59:00", durationSec = 600))
    }

    @Test
    fun `a tapped timestamp plays from that second`() {
        val tapped = mutableListOf<Long>()
        val text = ShowNotes.format("Jump to 12:34", 3600, styles) { tapped += it }
        val link = text.getLinkAnnotations(0, text.length).single().item as LinkAnnotation.Clickable
        link.linkInteractionListener!!.onClick(link)
        assertEquals(listOf(754L), tapped)
    }

    @Test
    fun `plain text notes keep their line breaks`() {
        val text = ShowNotes.format("Line one\nLine two", null, styles) {}
        assertTrue(text.text.contains("Line one\nLine two"))
    }

    // The view model, against the real repositories

    // viewModelScope runs on the main dispatcher; runBlocking on the main thread would wait on itself.
    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `an episode outside the library shows what a playlist cached`() =
        runBlocking {
            Dispatchers.setMain(UnconfinedTestDispatcher())
            val db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
            val stranger = EpisodeRef("00000000-0000-4000-8000-000000000001", "news-1")
            db.playlists().upsert(PlaylistEntity("p", "Commute", 0, 0))
            db.playlists().insertItems(
                listOf(
                    PlaylistItemEntity(
                        "p",
                        0,
                        stranger.podcastId,
                        stranger.guid,
                        title = "Monday's news",
                        podcastTitle = "Podnews",
                        enclosureUrl = "https://media.example.com/news.mp3",
                        durationSec = 600,
                    ),
                ),
            )
            val viewModel =
                EpisodeViewModel(
                    stranger,
                    LibraryRepository(db, FeedFetcher(OkHttpClient()), Clock { 0 }),
                    ListeningRepository(db),
                    SavedRepository(db),
                    DownloadRepository(db, folder.newFolder()),
                    ChaptersRepository(db),
                    BookmarkRepository(db),
                    DigestRepository(db),
                )
            val state = viewModel.state.filterNotNull().first()
            assertEquals("Monday's news", state.title)
            assertEquals("Podnews", state.podcastTitle)
            assertFalse(state.followed) // no show page to open
            assertTrue(state.playable)
            assertEquals(600L, state.durationSec)
            viewModel.viewModelScope.cancel()
            db.close()
            Dispatchers.resetMain()
        }

    /** A playlist file may name an episode without its audio; its page is one tap away. */
    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `an episode whose audio nobody knows still shows its cached name and date`() =
        runBlocking {
            Dispatchers.setMain(UnconfinedTestDispatcher())
            val db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
            val stranger = EpisodeRef("00000000-0000-4000-8000-000000000001", "news-1")
            db.playlists().upsert(PlaylistEntity("p", "Commute", 0, 0))
            db.playlists().insertItems(
                listOf(
                    PlaylistItemEntity(
                        "p",
                        0,
                        stranger.podcastId,
                        stranger.guid,
                        title = "Monday's news",
                        podcastTitle = "Podnews",
                        publishedAt = 1_796_000_000_000,
                    ),
                ),
            )
            val viewModel =
                EpisodeViewModel(
                    stranger,
                    LibraryRepository(db, FeedFetcher(OkHttpClient()), Clock { 0 }),
                    ListeningRepository(db),
                    SavedRepository(db),
                    DownloadRepository(db, folder.newFolder()),
                    ChaptersRepository(db),
                    BookmarkRepository(db),
                    DigestRepository(db),
                )
            val state = viewModel.state.filterNotNull().first()
            assertEquals("Monday's news", state.title)
            assertEquals("Podnews", state.podcastTitle)
            assertEquals(1_796_000_000_000, state.publishedAt)
            assertFalse(state.playable)
            viewModel.viewModelScope.cancel()
            db.close()
            Dispatchers.resetMain()
        }

    // Rows

    private val row = EpisodeRow(podcast.id, "a", "Episode A", 0, 2640, null, "Harbour Lights", null, null, false)

    @Test
    fun `a tap on a row opens the episode and its round button plays it`() {
        val calls = mutableListOf<String>()
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                HomeScreen(
                    HomeUiState(true, emptyList(), groupByShow(listOf(row))),
                    onEpisode = { calls += "open ${it.guid}" },
                    expandedShows = setOf(row.podcastId),
                    onPlay = { calls += "play ${it.guid}" },
                )
            }
        }
        compose.onNodeWithText("Episode A").performClick()
        compose.onNodeWithContentDescription("Play").performClick()
        assertEquals(listOf("open a", "play a"), calls)
    }

    @Test
    fun `the row of the episode playing offers pause`() {
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                HomeScreen(
                    HomeUiState(true, emptyList(), groupByShow(listOf(row))),
                    onEpisode = {},
                    expandedShows = setOf(row.podcastId),
                    nowPlaying = ref,
                )
            }
        }
        compose.onNodeWithContentDescription("Pause").assertIsDisplayed()
    }

    @Test
    fun `the library's Saved tab lists saved episodes`() {
        var opened: EpisodeRow? = null
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                LibraryScreen(
                    podcasts = emptyList(),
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
                    saved = listOf(row),
                    onOpenEpisode = { opened = it },
                )
            }
        }
        compose.onNodeWithText("Saved").performClick()
        compose.onNodeWithText("Episode A").performClick()
        assertEquals(row, opened)
    }

    @Test
    fun `an empty Saved tab says how to save`() {
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                LibraryScreen(
                    podcasts = emptyList(),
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
                    saved = emptyList(),
                )
            }
        }
        compose.onNodeWithText("Saved").performClick()
        compose.onNodeWithText("Nothing saved yet", substring = true).assertIsDisplayed()
    }
}
