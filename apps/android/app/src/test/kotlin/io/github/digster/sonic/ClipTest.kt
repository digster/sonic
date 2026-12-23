package io.github.digster.sonic

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import io.github.digster.sonic.core.model.Clip
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.playback.ClipPreview
import io.github.digster.sonic.ui.clip.ClipActions
import io.github.digster.sonic.ui.clip.ClipChooser
import io.github.digster.sonic.ui.clip.ClipDraft
import io.github.digster.sonic.ui.clip.ClipEditor
import io.github.digster.sonic.ui.theme.SonicTheme
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.io.IOException

/** Making a clip: what is cut when, and what the sheet shows. The rules of the range are fixtures/clips'. */
@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class ClipTest {
    @get:Rule
    val compose = createComposeRule()

    @get:Rule
    val folder = TemporaryFolder()

    private val draft = ClipDraft(EpisodeRef("p", "a"), "Rye bread, slowly", momentSec = 754, durationSec = 2_640)

    private class HeardPreview : ClipPreview {
        val heard = mutableListOf<String>()
        override val isPlaying = MutableStateFlow(false)

        override fun play(file: File) {
            heard += file.name
            isPlaying.value = true
        }

        override fun stop() {
            isPlaying.value = false
        }
    }

    private val preview = HeardPreview()
    private val made = mutableListOf<Clip>()
    private var answer: suspend (Clip) -> File = { folder.newFile("${it.startSec}-${it.endSec}") }
    private val editor =
        ClipEditor(
            draft,
            Clip(724, 754),
            make = {
                made += it
                answer(it)
            },
            preview,
            CoroutineScope(UnconfinedTestDispatcher()),
        )

    @Test
    fun `what was heard is what is shared, cut once`() {
        val shared = mutableListOf<String>()
        editor.listen()
        assertEquals(listOf("724-754"), preview.heard)
        editor.share { shared += it.name }
        assertEquals(listOf("724-754"), shared)
        assertFalse(preview.isPlaying.value) // the list of apps opens over silence
        assertEquals(1, made.size)
    }

    @Test
    fun `moving an end makes it another clip, and stops the one that plays`() {
        editor.listen()
        editor.endAt(760)
        assertFalse(preview.isPlaying.value)
        editor.listen()
        assertEquals(listOf(Clip(724, 754), Clip(724, 760)), made)
        editor.listen() // a second time stops it
        assertFalse(preview.isPlaying.value)
        assertEquals(2, made.size)
    }

    @Test
    fun `the ends stay near the moment`() {
        editor.startAt(0)
        assertEquals(Clip(604, 724), editor.clip) // 150 s before, and at most two minutes long
        editor.endAt(5_000)
        assertEquals(Clip(784, 904), editor.clip)
        assertEquals(0L..180L, draft.copy(momentSec = 30).reach)
        assertEquals(2_490L..2_640L, draft.copy(momentSec = 2_640).reach)
        assertEquals(0L..20L, draft.copy(momentSec = 5, durationSec = 20).reach)
    }

    @Test
    fun `one that cannot be made says so, and can be tried again`() {
        answer = { throw IOException("no network") }
        editor.listen()
        assertTrue(editor.hasFailed)
        assertFalse(editor.isMaking)
        answer = { folder.newFile("again") }
        editor.listen()
        assertFalse(editor.hasFailed)
        assertEquals(listOf("again"), preview.heard)
    }

    @Test
    fun `a clip that was moved on from is not played when it is done after all`() {
        val slow = CompletableDeferred<File>()
        answer = { slow.await() }
        editor.listen()
        assertTrue(editor.isMaking)
        editor.startAt(730)
        assertFalse(editor.isMaking)
        slow.complete(folder.newFile("late"))
        assertEquals(emptyList<String>(), preview.heard)
    }

    @Test
    fun `the sheet shows the clip and moves its ends by a second`() {
        val asked = mutableListOf<String>()
        compose.setContent {
            SonicTheme {
                ClipChooser(
                    draft,
                    Clip(724, 754),
                    isMaking = false,
                    isListening = false,
                    hasFailed = true,
                    object : ClipActions {
                        override fun startAt(sec: Long) {
                            asked += "start $sec"
                        }

                        override fun endAt(sec: Long) {
                            asked += "end $sec"
                        }

                        override fun listen() {
                            asked += "listen"
                        }

                        override fun share() {
                            asked += "share"
                        }
                    },
                )
            }
        }
        compose.onNodeWithText("12:04 – 12:34 · 30 seconds").assertIsDisplayed()
        compose.onNodeWithText("The clip could not be made", substring = true).assertIsDisplayed()
        compose.onNodeWithContentDescription("Start one second earlier").performClick()
        compose.onNodeWithContentDescription("End one second later").performClick()
        compose.onNodeWithText("Listen").performScrollTo().performClick()
        compose.onNodeWithText("Share").performScrollTo().performClick()
        assertEquals(listOf("start 723", "end 755", "listen", "share"), asked)
    }

    @Test
    fun `while it is made nothing else can be asked for`() {
        compose.setContent {
            SonicTheme {
                ClipChooser(
                    draft,
                    Clip(724, 754),
                    isMaking = true,
                    isListening = false,
                    hasFailed = false,
                    object : ClipActions {
                        override fun startAt(sec: Long) = Unit

                        override fun endAt(sec: Long) = Unit

                        override fun listen() = Unit

                        override fun share() = Unit
                    },
                )
            }
        }
        compose.onNodeWithText("Making it…").performScrollTo().assertIsNotEnabled()
        compose.onNodeWithText("Listen").assertIsNotEnabled()
    }
}
