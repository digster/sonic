package io.github.digster.sonic

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import io.github.digster.sonic.core.data.db.PlaylistEntity
import io.github.digster.sonic.core.data.db.PlaylistItemRow
import io.github.digster.sonic.core.data.db.PlaylistSummary
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.library.AddShowState
import io.github.digster.sonic.ui.library.LibraryScreen
import io.github.digster.sonic.ui.playlist.AddToPlaylistDialog
import io.github.digster.sonic.ui.playlist.PlaylistActions
import io.github.digster.sonic.ui.playlist.PlaylistScreen
import io.github.digster.sonic.ui.playlist.sourceLabel
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The playlist screen, the Library's Playlists tab and the add-to-playlist dialog. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class PlaylistScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val playlist = PlaylistEntity("6f1c2d3e-4a5b-4c6d-8e7f-901a2b3c4d5e", "Commute", 0, 0, source = "spotify")

    private fun row(
        position: Int,
        guid: String,
        title: String,
        playable: Boolean = true,
    ) = PlaylistItemRow(position, podcast.id, guid, title, "Harbour Lights", null, 2640, null, false, playable)

    private val rows =
        listOf(
            row(0, "a", "Episode A"),
            row(1, "x", "Episode X", playable = false),
            row(2, "b", "Episode B"),
            row(3, "c", "Episode C"),
        )

    private fun ref(guid: String) = EpisodeRef(podcast.id, guid)

    private class Recorder : PlaylistActions {
        val calls = mutableListOf<String>()

        override fun play(
            first: EpisodeRef,
            following: List<EpisodeRef>,
        ) {
            calls += "play ${first.guid} then ${following.joinToString(",") { it.guid }}"
        }

        override fun remove(ref: EpisodeRef) {
            calls += "remove ${ref.guid}"
        }

        override fun reorder(order: List<EpisodeRef>) {
            calls += "order ${order.joinToString(",") { it.guid }}"
        }

        override fun rename(name: String) {
            calls += "rename $name"
        }

        override fun delete() {
            calls += "delete"
        }
    }

    private fun show(items: List<PlaylistItemRow>?): Recorder {
        val actions = Recorder()
        compose.setContent {
            SonicTheme(dynamicColor = false) { PlaylistScreen(playlist, items, actions, onBack = {}) }
        }
        return actions
    }

    @Test
    fun `play all plays the first playable episode and queues the rest, skipping ones without audio`() {
        val actions = show(rows)
        compose.onNodeWithText("4 episodes").assertIsDisplayed()
        compose.onNodeWithText("Imported from Spotify").assertIsDisplayed()
        compose.onNodeWithText("Play all").performClick()
        assertEquals(listOf("play a then b,c"), actions.calls)
    }

    @Test
    fun `tapping an episode plays from there, and one without audio says why and does nothing`() {
        val actions = show(rows)
        compose.onNodeWithText("Follow the show to play this", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Episode X").performClick()
        assertEquals(emptyList<String>(), actions.calls)
        compose.onNodeWithText("Episode B").performClick()
        assertEquals(listOf("play b then c"), actions.calls)
    }

    @Test
    fun `nothing playable means Play all is off`() {
        show(listOf(row(0, "x", "Episode X", playable = false)))
        compose.onNodeWithText("Play all").assertIsNotEnabled()
    }

    @Test
    fun `an empty playlist says how to fill it`() {
        show(emptyList())
        compose.onNodeWithText("No episodes yet", substring = true).assertIsDisplayed()
    }

    @Test
    fun `rename starts from the current name and refuses a blank one`() {
        val actions = show(rows)
        compose.onNodeWithContentDescription("More").performClick()
        compose.onNodeWithText("Rename").performClick()
        // The field starts with the current name (the title bar shows it too).
        compose.onNode(hasText("Commute") and hasAnyAncestor(isDialog())).assertIsDisplayed()
        val confirm = hasText("Rename") and hasAnyAncestor(isDialog())
        compose.onNodeWithText("Name").performTextReplacement("   ")
        compose.onNode(confirm).assertIsNotEnabled()
        compose.onNodeWithText("Name").performTextReplacement("Evening")
        compose.onNode(confirm).performClick()
        assertEquals(listOf("rename Evening"), actions.calls)
    }

    @Test
    fun `delete asks first`() {
        val actions = show(rows)
        compose.onNodeWithContentDescription("More").performClick()
        compose.onNodeWithText("Delete").performClick()
        compose.onNodeWithText("Delete \u201cCommute\u201d?").assertIsDisplayed()
        assertEquals(emptyList<String>(), actions.calls)
        compose.onNode(hasText("Delete") and hasAnyAncestor(isDialog())).performClick()
        assertEquals(listOf("delete"), actions.calls)
    }

    @Test
    fun `the library's playlists tab lists playlists and makes new ones`() {
        var opened: String? = null
        var created: String? = null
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
                    playlists = listOf(PlaylistSummary(playlist.id, "Commute", "spotify", 1)),
                    onOpenPlaylist = { opened = it },
                    onCreatePlaylist = { created = it },
                    onImportPlaylists = {},
                )
            }
        }
        compose.onNodeWithText("Playlists").performClick()
        compose.onNodeWithText("1 episode · Spotify").assertIsDisplayed()
        compose.onNodeWithText("Commute").performClick()
        assertEquals(playlist.id, opened)

        compose.onNodeWithContentDescription("New playlist").performClick()
        compose.onNodeWithText("Create").assertIsNotEnabled()
        compose.onNodeWithText("Name").performTextInput("Long drives")
        compose.onNodeWithText("Create").assertIsEnabled().performClick()
        assertEquals("Long drives", created)
    }

    @Test
    fun `the add-to-playlist dialog picks a playlist or starts a new one`() {
        var picked: PlaylistSummary? = null
        var newOne = false
        val summaries = listOf(PlaylistSummary("1", "Commute", null, 3), PlaylistSummary("2", "Long drives", null, 0))
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                AddToPlaylistDialog(summaries, onPick = { picked = it }, onNew = { newOne = true }, onDismiss = {})
            }
        }
        compose.onNodeWithText("3 episodes").assertIsDisplayed()
        compose.onNodeWithText("Long drives").performClick()
        assertEquals(summaries[1], picked)
        compose.onNodeWithText("New playlist").performClick()
        assertEquals(true, newOne)
    }

    @Test
    fun `source tags read as words`() {
        assertEquals("Spotify", sourceLabel("spotify"))
        assertEquals("Apple Podcasts", sourceLabel("apple-podcasts"))
        assertEquals("Pocket Casts Export", sourceLabel("pocket-casts-export"))
    }
}
