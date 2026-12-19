package io.github.digster.sonic.core.playback

import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class UpNextTest {
    private fun ref(guid: String) = EpisodeRef("917393e3-1b1e-5cef-ace4-edaa54e1f810", guid)

    @Test
    fun `the first entry that can play is taken and the ones before it are dropped`() =
        runTest {
            val queue = ArrayDeque(listOf(ref("gone"), ref("no-audio"), ref("b"), ref("c")))
            val playable = setOf("b", "c")
            val next = takeNextPlayable({ queue.removeFirstOrNull() }) { it.guid.takeIf { guid -> guid in playable } }
            assertEquals(ref("b") to "b", next)
            // "c" stays queued for the episode after.
            assertEquals(listOf(ref("c")), queue.toList())
        }

    @Test
    fun `an empty queue, or one where nothing can play, ends continuous play`() =
        runTest {
            assertNull(takeNextPlayable({ null }) { "never" })
            val queue = ArrayDeque(listOf(ref("x"), ref("y")))
            assertNull(takeNextPlayable<String>({ queue.removeFirstOrNull() }) { null })
            assertEquals(0, queue.size)
        }
}
