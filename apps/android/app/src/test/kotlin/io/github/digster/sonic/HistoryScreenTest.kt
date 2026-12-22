package io.github.digster.sonic

import android.content.res.Configuration
import android.view.View
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToIndex
import androidx.compose.ui.test.performScrollToNode
import io.github.digster.sonic.core.data.ListeningHistory
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.HeardEpisode
import io.github.digster.sonic.core.model.ListeningDay
import io.github.digster.sonic.ui.history.HistoryScreen
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.time.LocalDate
import java.util.Locale

/** Listening history: its days, what an episode's row says, and reading further back. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "en-rGB-w411dp-h891dp")
class HistoryScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val today = LocalDate.parse("2026-12-22")
    private var asked = 0
    private var opened: String? = null

    private fun heard(
        guid: String,
        listenedSec: Long,
        finished: Boolean = false,
    ) = HeardEpisode(EpisodeRef(podcast.id, guid), 0, listenedSec, finished)

    private fun row(
        guid: String,
        title: String?,
    ) = EpisodeRow(podcast.id, guid, title, 0, 1800, null, "Harbour Lights", null, null, false)

    private fun show(history: ListeningHistory?) =
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                HistoryScreen(
                    history,
                    onBack = {},
                    onOpen = { opened = it.guid },
                    onPlay = {},
                    onEpisodeMore = {},
                    onMore = { asked++ },
                    today = today,
                )
            }
        }

    @Test
    fun `days are named, with how long was listened`() {
        show(
            ListeningHistory(
                listOf(
                    ListeningDay(today, listOf(heard("a", 1920), heard("b", 2400, finished = true))),
                    ListeningDay(today.minusDays(1), listOf(heard("a", 600))),
                    ListeningDay(today.minusDays(8), listOf(heard("a", 60))),
                    ListeningDay(LocalDate.parse("2025-12-31"), listOf(heard("a", 45))),
                ),
                listOf(row("a", "Fog"), row("b", "Tides")).associateBy { EpisodeRef(it.podcastId, it.guid) },
                more = false,
            ),
        )
        compose.onNodeWithText("Today").assertIsDisplayed()
        compose.onNodeWithText("1 h 12 min").assertIsDisplayed()
        compose.onNodeWithText("40 min listened · finished", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Yesterday").assertIsDisplayed()
        compose.onNode(hasScrollToNodeAction()).performScrollToNode(hasText("31 December 2025", substring = true))
        compose.onNodeWithText("14 December", substring = true).assertIsDisplayed()
        compose.onNodeWithText("31 December 2025", substring = true).assertIsDisplayed()
        assertEquals(0, asked)
    }

    @Test
    fun `the days are named anew when the phone's language changes`() {
        lateinit var view: View
        val day = ListeningDay(LocalDate.parse("2026-12-14"), listOf(heard("a", 60)))
        compose.setContent {
            view = LocalView.current
            SonicTheme(dynamicColor = false) {
                HistoryScreen(
                    ListeningHistory(listOf(day), emptyMap(), more = false),
                    {},
                    {},
                    {},
                    {},
                    {},
                    today = today,
                )
            }
        }
        compose.onNodeWithText("14 December", substring = true).assertIsDisplayed()
        // As Android tells a window of it.
        compose.runOnUiThread {
            view.dispatchConfigurationChanged(
                Configuration(view.resources.configuration).apply { setLocale(Locale.FRANCE) },
            )
        }
        compose.onNodeWithText("lundi 14 décembre").assertIsDisplayed()
    }

    @Test
    fun `an episode opens, and one nothing knows any more says so`() {
        show(
            ListeningHistory(
                listOf(ListeningDay(today, listOf(heard("a", 60), heard("gone", 60)))),
                listOf(row("a", "Fog"), row("gone", null)).associateBy { EpisodeRef(it.podcastId, it.guid) },
                more = false,
            ),
        )
        compose.onNodeWithText("An episode no longer in your library").assertIsDisplayed().performClick()
        compose.onAllNodesWithContentDescription("Play").assertCountEquals(1)
        assertEquals(null, opened)
        compose.onNodeWithText("Fog").performClick()
        assertEquals("a", opened)
    }

    @Test
    fun `the days before are asked for at the end of the list, and not sooner`() {
        val guids = (1..40).map { "e$it" }
        show(
            ListeningHistory(
                listOf(ListeningDay(today, guids.map { heard(it, 60) })),
                guids.map { row(it, "Episode $it") }.associateBy { EpisodeRef(it.podcastId, it.guid) },
                more = true,
            ),
        )
        compose.waitForIdle()
        assertEquals(0, asked)
        compose.onNode(hasScrollToNodeAction()).performScrollToIndex(41)
        compose.waitForIdle()
        assertEquals(1, asked)
    }

    @Test
    fun `an empty history says what it is for`() {
        show(ListeningHistory(emptyList(), emptyMap(), more = false))
        compose.onNodeWithText("What you listen to appears here, by day.").assertIsDisplayed()
    }
}
