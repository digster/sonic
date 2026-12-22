package io.github.digster.sonic

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.SaverScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import io.github.digster.sonic.core.data.db.BookmarkRow
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.playback.PlayerState
import io.github.digster.sonic.core.playback.SleepSetting
import io.github.digster.sonic.ui.bookmarks.BookmarkActions
import io.github.digster.sonic.ui.bookmarks.BookmarkDraft
import io.github.digster.sonic.ui.bookmarks.BookmarksScreen
import io.github.digster.sonic.ui.library.AddShowState
import io.github.digster.sonic.ui.library.LibraryScreen
import io.github.digster.sonic.ui.player.PlayerActions
import io.github.digster.sonic.ui.player.PlayerScreen
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Bookmarking a moment in the player, and the page that lists every bookmark. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class BookmarksTest {
    @get:Rule
    val compose = createComposeRule()

    private val calls = mutableListOf<String>()

    private val actions =
        object : BookmarkActions {
            override fun play(
                ref: EpisodeRef,
                positionSec: Long,
            ) {
                calls += "play ${ref.guid} $positionSec"
            }

            override fun edit(bookmark: BookmarkDraft) {
                calls += "edit ${bookmark.id} ${bookmark.positionSec} ${bookmark.note}"
            }
        }

    private object NoPlayer : PlayerActions {
        override fun togglePlayPause() = Unit

        override fun seekBack() = Unit

        override fun seekForward() = Unit

        override fun seekTo(positionMs: Long) = Unit

        override fun setSpeed(speed: Float) = Unit

        override fun setSleep(setting: SleepSetting) = Unit
    }

    private fun row(
        id: String,
        guid: String,
        positionSec: Long,
        note: String?,
        madeAt: Long,
    ) = BookmarkRow(id, podcast.id, guid, positionSec, note, madeAt, "Episode $guid", "Harbour Lights", null, 0, 1800)

    private fun page(bookmarks: List<BookmarkRow>?) =
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                BookmarksScreen(
                    bookmarks,
                    actions,
                    onBack = {},
                    onOpenEpisode = { calls += "open ${it.guid}" },
                    onExport = { calls += "export" },
                )
            }
        }

    @Test
    fun `the player bookmarks its episode at the moment of the tap`() {
        var state by mutableStateOf(PlayerState())
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                PlayerScreen(
                    state,
                    SleepSetting.Off,
                    NoPlayer,
                    onClose = {},
                    onBookmark = { ref, positionSec -> calls += "add ${ref.guid} $positionSec" },
                )
            }
        }
        val flag = compose.onNodeWithContentDescription("Bookmark this moment")
        flag.assertIsNotEnabled()
        state =
            PlayerState(EpisodeRef(podcast.id, "a"), "Fog", "Harbour Lights", isPlaying = true, positionMs = 754_900)
        flag.performClick()
        assertEquals(listOf("add a 754"), calls)
    }

    @Test
    fun `a bookmark being written is kept when the phone is turned`() {
        val scope = SaverScope { true }
        val new = BookmarkDraft(EpisodeRef("p", "a"), 754)
        for (draft in listOf(null, new, new.copy(id = "1", note = "The horn"))) {
            val saved = with(BookmarkDraft.Saver) { scope.save(draft) }
            assertEquals(draft, saved?.let(BookmarkDraft.Saver::restore))
        }
    }

    @Test
    fun `bookmarks are listed under their episodes, and one plays from its moment`() {
        page(
            listOf(
                row("1", "a", 3723, null, madeAt = 1),
                row("2", "b", 5, "Low tide", madeAt = 3),
                row("3", "a", 754, "The horn", madeAt = 2),
            ),
        )
        compose.onNodeWithText("Episode a").performClick()
        compose.onNodeWithText("The horn").performClick()
        compose.onNodeWithText("1:02:03").assertIsDisplayed()
        compose.onNodeWithText("No note").assertIsDisplayed()
        compose.onNodeWithText("Export").performClick()
        assertEquals(listOf("open a", "play a 754", "export"), calls)
    }

    @Test
    fun `a bookmark's pencil opens it with its note`() {
        page(listOf(row("1", "a", 754, "The horn", madeAt = 1)))
        compose.onNodeWithContentDescription("Edit bookmark").performClick()
        assertEquals(listOf("edit 1 754 The horn"), calls)
    }

    @Test
    fun `with no bookmarks the page says how to make one, and has nothing to export`() {
        page(emptyList())
        compose.onNodeWithText("Bookmark a moment with the flag", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Export").assertDoesNotExist()
    }

    @Test
    fun `Library's Saved tab leads to them, also when no episode is saved`() {
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                LibraryScreen(
                    podcasts = listOf(podcast),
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
                    bookmarkCount = 2,
                    onOpenBookmarks = { calls += "bookmarks" },
                )
            }
        }
        compose.onNodeWithText("Saved").performClick()
        compose.onNodeWithText("Nothing saved yet", substring = true).assertIsDisplayed()
        compose.onNodeWithText("2 moments").performClick()
        assertEquals(listOf("bookmarks"), calls)
    }
}
