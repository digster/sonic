package io.github.digster.sonic

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasScrollToIndexAction
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.swipeUp
import io.github.digster.sonic.core.data.transcripts.TranscriptParagraph
import io.github.digster.sonic.core.data.transcripts.TranscriptResult
import io.github.digster.sonic.ui.theme.SonicTheme
import io.github.digster.sonic.ui.transcript.TranscriptScreen
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** A transcript that follows the episode, is searched, and plays from a tap. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class TranscriptScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private val calls = mutableListOf<String>()
    private var current by mutableStateOf<Int?>(null)

    private val long =
        TranscriptResult.Found(
            (0 until 60).map { TranscriptParagraph(it * 10_000L, if (it % 3 == 0) "Ada" else "Ben", "Paragraph $it.") },
        )

    private fun show(
        result: TranscriptResult?,
        found: Int? = null,
    ) = compose.setContent {
        SonicTheme(dynamicColor = false) {
            TranscriptScreen(
                "Fog signals",
                result,
                current,
                onBack = {},
                onPlayFrom = { calls += "play $it" },
                onRetry = { calls += "retry" },
                found = found,
            )
        }
    }

    @Test
    fun `one that the Mac wrote down says so`() {
        show(TranscriptResult.Found(listOf(TranscriptParagraph(0, null, "Welcome back.")), isMade = true))
        compose.onNodeWithText("Welcome back.").assertIsDisplayed()
        compose.onNodeWithText("Written down by your Mac", substring = true).assertIsDisplayed()
    }

    @Test
    fun `a paragraph plays from its start, and says who speaks when that changes`() {
        show(long)
        compose.onNodeWithText("0:00 · Ada").assertIsDisplayed()
        compose.onNodeWithText("0:10 · Ben").assertIsDisplayed()
        compose.onNodeWithText("0:20").assertIsDisplayed()
        compose.onNodeWithText("Paragraph 1.").performClick()
        assertEquals(listOf("play 10000"), calls)
    }

    @Test
    fun `it follows the episode until it is moved, and goes back when asked`() {
        current = 30
        show(long)
        compose.onNodeWithText("Paragraph 30.").assertIsDisplayed().assertIsSelected()
        current = 40
        compose.onNodeWithText("Paragraph 40.").assertIsDisplayed()
        compose.onNodeWithText("Back to now").assertDoesNotExist()

        compose.onNode(hasScrollToIndexAction()).performTouchInput { swipeUp() }
        current = 5
        compose.onNodeWithText("Paragraph 5.").assertDoesNotExist()
        compose.onNodeWithText("Back to now").performClick()
        compose.onNodeWithText("Paragraph 5.").assertIsDisplayed()
        compose.onNodeWithText("Back to now").assertDoesNotExist()
    }

    @Test
    fun `opened from search it is at what was found, even while the episode plays elsewhere`() {
        current = 5
        show(long, found = 30)
        compose.onNodeWithText("Paragraph 30.").assertIsDisplayed()
        compose.onNodeWithText("Paragraph 5.").assertDoesNotExist()
        current = 6
        compose.onNodeWithText("Paragraph 30.").assertIsDisplayed()
        compose.onNodeWithText("Back to now").performClick()
        compose.onNodeWithText("Paragraph 6.").assertIsDisplayed()
    }

    @Test
    fun `a search lists the paragraphs that match, which still play from their start`() {
        show(long)
        compose.onNodeWithContentDescription("Search the transcript").performClick()
        compose.onNode(hasSetTextAction()).performTextInput("42 ada")
        compose.onNodeWithText("Paragraph 1.").assertDoesNotExist()
        compose.onNodeWithText("7:00 · Ada").assertIsDisplayed()
        compose.onNodeWithText("Paragraph 42.").performClick()
        assertEquals(listOf("play 420000"), calls)
    }

    @Test
    fun `a transcript without times is only read`() {
        show(TranscriptResult.Found(listOf(TranscriptParagraph(null, null, "Only words."))))
        compose.onNodeWithText("Only words.").performClick()
        assertEquals(emptyList<String>(), calls)
    }

    @Test
    fun `one that could not be fetched can be asked for again`() {
        show(TranscriptResult.Failed("HTTP 503"))
        compose.onNodeWithText("HTTP 503", substring = true).assertIsDisplayed()
        compose.onNodeWithContentDescription("Search the transcript").assertDoesNotExist()
        compose.onNodeWithText("Try again").performClick()
        assertEquals(listOf("retry"), calls)
    }
}
