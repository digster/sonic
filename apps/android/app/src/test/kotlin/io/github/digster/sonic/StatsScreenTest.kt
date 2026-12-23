package io.github.digster.sonic

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import io.github.digster.sonic.core.data.Heard
import io.github.digster.sonic.core.data.db.HeardShow
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.ListeningStretch
import io.github.digster.sonic.ui.stats.StatsScreen
import io.github.digster.sonic.ui.stats.gridStep
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId

/** The stats page; the sums themselves are `ListeningStatsTest`'s. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "en-rGB-w411dp-h891dp")
class StatsScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val zone = ZoneId.of("Europe/London")

    private fun stretch(
        at: String,
        seconds: Long,
        show: String = "a",
    ) = ListeningStretch(
        EpisodeRef(show, at),
        LocalDateTime
            .parse(at)
            .atZone(zone)
            .toInstant()
            .toEpochMilli(),
        seconds,
        completed = true,
    )

    private fun show(vararg stretches: ListeningStretch): List<String> {
        val opened = mutableListOf<String>()
        val shows = listOf(HeardShow("a", "Copper Hour", null, true), HeardShow("b", null, null, false))
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                StatsScreen(
                    Heard(stretches.toList(), shows.associateBy { it.podcastId }),
                    onBack = {},
                    onOpenShow = { opened += it },
                    today = LocalDate.of(2026, 12, 23),
                    zone = zone,
                )
            }
        }
        return opened
    }

    @Test
    fun `this week comes first, with its shows, and the weeks before are a tap away`() {
        val opened =
            show(
                stretch("2026-12-22T08:00", 3_600),
                stretch("2026-12-23T08:00", 600, "b"),
                stretch("2026-12-16T08:00", 120),
            )
        compose.onNodeWithText("1 h 10 min").assertIsDisplayed()
        compose.onNodeWithText("2 episodes · 2 finished").assertIsDisplayed()
        compose.onNodeWithText("A show you no longer follow").performClick()
        compose.onNodeWithText("Copper Hour").performClick()
        assertEquals(listOf("a"), opened)
        compose.onNodeWithContentDescription("Later").assertIsNotEnabled()
        compose.onNodeWithContentDescription("Earlier").performClick()
        compose.onNodeWithText("14 Dec – 20 Dec").assertIsDisplayed()
        compose.onNodeWithContentDescription("Earlier").assertIsNotEnabled()
        compose.onNodeWithContentDescription("Later").performClick()
        compose.onNodeWithText("1 h 10 min").assertIsDisplayed()
    }

    @Test
    fun `a tapped bar says what it stands for, until it is tapped again`() {
        show(stretch("2026-12-22T08:00", 3_600), stretch("2026-12-23T08:00", 600, "b"))
        val tuesday = compose.onNodeWithContentDescription("Tuesday 22 December: 1 h")
        tuesday.performClick()
        compose.onNodeWithText("Tuesday 22 December").assertIsDisplayed()
        tuesday.performClick()
        compose.onNodeWithText("1 h 10 min").assertIsDisplayed()
        compose.onNodeWithContentDescription("Sunday 27 December: Nothing heard").assertIsDisplayed()
    }

    @Test
    fun `a year has its months, and all time no bar of its own while there is one year`() {
        show(stretch("2026-03-02T08:00", 600), stretch("2026-12-23T08:00", 600, "b"))
        compose.onNodeWithText("Year").performClick()
        compose.onNodeWithContentDescription("March 2026: 10 min").assertIsDisplayed()
        compose.onNodeWithText("All time").performClick()
        compose.onNodeWithText("20 min").assertIsDisplayed()
        compose.onNodeWithContentDescription("2026: 20 min").assertDoesNotExist()
    }

    @Test
    fun `the lines of the chart are at round times, three at most`() {
        assertEquals(5 * 60L, gridStep(0))
        assertEquals(5 * 60L, gridStep(15 * 60))
        assertEquals(10 * 60L, gridStep(15 * 60 + 1))
        assertEquals(60 * 60L, gridStep(3 * 3600))
        assertEquals(2 * 3600L, gridStep(3 * 3600 + 1))
        for (most in listOf(50L, 5_000, 50_000, 500_000, 5_000_000, 50_000_000)) {
            assertEquals("$most", true, most <= 3 * gridStep(most))
        }
    }
}
