package io.github.digster.sonic

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.SemanticsNodeInteraction
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeLeft
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.data.db.QueueRow
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.episode.EpisodeActionHandler
import io.github.digster.sonic.ui.episode.EpisodeActionsSheet
import io.github.digster.sonic.ui.episode.EpisodeTarget
import io.github.digster.sonic.ui.home.HomeScreen
import io.github.digster.sonic.ui.home.HomeUiState
import io.github.digster.sonic.ui.home.groupByShow
import io.github.digster.sonic.ui.theme.SonicTheme
import io.github.digster.sonic.ui.upnext.UpNextScreen
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

private fun queued(
    position: Int,
    guid: String,
    title: String,
) = QueueRow(position, podcast.id, guid, title, "Harbour Lights", null, 2640, null, false)

/** Up Next and the episode actions sheet. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class UpNextScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val rows = listOf(queued(0, "a", "Episode A"), queued(1, "b", "Episode B"), queued(2, "c", "Episode C"))

    /** Records what the screen asked for. */
    private class Calls {
        var played: EpisodeRef? = null
        var removed: EpisodeRef? = null
        var order: List<String>? = null
        var cleared = false
    }

    private fun show(rows: List<QueueRow>?): Calls {
        val calls = Calls()
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                UpNextScreen(
                    rows = rows,
                    onBack = {},
                    onPlay = { calls.played = it },
                    onRemove = { calls.removed = it },
                    onReorder = { refs -> calls.order = refs.map { it.guid } },
                    onClear = { calls.cleared = true },
                )
            }
        }
        return calls
    }

    /** Runs a screen-reader custom action, the way TalkBack's actions menu does. */
    private fun SemanticsNodeInteraction.customAction(label: String) {
        val actions = fetchSemanticsNode().config[SemanticsActions.CustomActions]
        val action =
            actions.firstOrNull { it.label == label } ?: error("no action $label in ${actions.map { it.label }}")
        compose.runOnIdle { action.action() }
    }

    private fun SemanticsNodeInteraction.customActionLabels(): List<String> =
        fetchSemanticsNode().config[SemanticsActions.CustomActions].map { it.label }

    @Test
    fun `an empty queue says how to fill it and offers no Clear`() {
        show(emptyList())
        compose.onNodeWithText("Nothing queued", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Clear").assertDoesNotExist()
    }

    @Test
    fun `while loading nothing is shown rather than the empty message`() {
        show(null)
        compose.onNodeWithText("Nothing queued", substring = true).assertDoesNotExist()
    }

    @Test
    fun `tapping a queued episode plays it`() {
        val calls = show(rows)
        compose.onNodeWithText("Episode B").performClick()
        assertEquals(EpisodeRef(podcast.id, "b"), calls.played)
    }

    @Test
    fun `screen readers can move rows up and down`() {
        val calls = show(rows)
        // The first row cannot go up, the last cannot go down.
        assertEquals(listOf("Move down", "Remove"), compose.onNodeWithText("Episode A").customActionLabels())
        assertEquals(listOf("Move up", "Remove"), compose.onNodeWithText("Episode C").customActionLabels())

        compose.onNodeWithText("Episode A").customAction("Move down")
        assertEquals(listOf("b", "a", "c"), calls.order)
        // The list on screen follows at once, so the next move starts from the new order.
        compose.onNodeWithText("Episode C").customAction("Move up")
        assertEquals(listOf("b", "c", "a"), calls.order)
    }

    @Test
    fun `remove takes a row out at once`() {
        val calls = show(rows)
        compose.onNodeWithText("Episode B").customAction("Remove")
        assertEquals(EpisodeRef(podcast.id, "b"), calls.removed)
        compose.onNodeWithText("Episode B").assertDoesNotExist()
    }

    @Test
    fun `swiping a row away removes it`() {
        val calls = show(rows)
        compose.onNodeWithText("Episode C").performTouchInput { swipeLeft() }
        compose.waitForIdle()
        assertEquals(EpisodeRef(podcast.id, "c"), calls.removed)
    }

    @Test
    fun `clear asks first`() {
        val calls = show(rows)
        compose.onNodeWithText("Clear").performClick()
        compose.onNodeWithText("Removes 3 episodes from Up Next.").assertIsDisplayed()
        assertFalse(calls.cleared)
        compose.onNodeWithText("Cancel").performClick()
        assertFalse(calls.cleared)

        compose.onNodeWithText("Clear").performClick()
        compose.onNodeWithText("Clear Up Next?").assertIsDisplayed()
        // Two "Clear"s are on screen now: the top bar's and the dialog's.
        compose.onNode(hasText("Clear") and hasAnyAncestor(isDialog())).performClick()
        assertTrue(calls.cleared)
        compose.onNodeWithText("Nothing queued", substring = true).assertIsDisplayed()
    }

    @Test
    fun `the actions sheet queues and marks episodes, then closes`() {
        val calls = mutableListOf<String>()
        val handler =
            object : EpisodeActionHandler {
                override fun share(
                    ref: EpisodeRef,
                    positionSec: Long?,
                ) {
                    calls += "share ${ref.guid}"
                }

                override fun play(ref: EpisodeRef) {
                    calls += "play ${ref.guid}"
                }

                override fun playNext(ref: EpisodeRef) {
                    calls += "next ${ref.guid}"
                }

                override fun playLast(ref: EpisodeRef) {
                    calls += "last ${ref.guid}"
                }

                override fun setPlayed(
                    ref: EpisodeRef,
                    played: Boolean,
                ) {
                    calls += "played=$played ${ref.guid}"
                }

                override fun addToPlaylist(target: EpisodeTarget) {
                    calls += "playlist ${target.ref.guid}"
                }

                override fun download(ref: EpisodeRef) {
                    calls += "download ${ref.guid}"
                }

                override fun removeDownload(ref: EpisodeRef) {
                    calls += "remove download ${ref.guid}"
                }

                override fun setSaved(
                    ref: EpisodeRef,
                    saved: Boolean,
                ) {
                    calls += "saved=$saved"
                }
            }
        var target by mutableStateOf<EpisodeTarget?>(EpisodeTarget(EpisodeRef(podcast.id, "a"), "Episode A", false))
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                target?.let { EpisodeActionsSheet(it, handler, onDismiss = { target = null }) }
            }
        }
        compose.onNodeWithText("Play next").performClick()
        compose.waitForIdle()
        assertNull(target)

        target = EpisodeTarget(EpisodeRef(podcast.id, "b"), "Episode B", played = true)
        // A played episode offers the way back.
        compose.onNodeWithText("Mark as played").assertDoesNotExist()
        compose.onNodeWithText("Mark as unplayed").performScrollTo().performClick()
        assertEquals(listOf("next a", "played=false b"), calls)
    }

    @Test
    fun `an episode's more button opens its actions`() {
        val row = EpisodeRow(podcast.id, "a", "Episode A", 0, 2640, null, "Harbour Lights", null, null, false)
        var opened: EpisodeRow? = null
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                HomeScreen(
                    HomeUiState(true, emptyList(), groupByShow(listOf(row))),
                    onEpisode = {},
                    expandedShows = setOf(row.podcastId),
                    onEpisodeMore = { opened = it },
                )
            }
        }
        compose.onNodeWithContentDescription("Episode actions").performClick()
        assertEquals(row, opened)
    }
}
