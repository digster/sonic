package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class QueueRepositoryTest {
    private val db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
    private val queue = QueueRepository(db)
    private val a = EpisodeRef("p", "a")
    private val b = EpisodeRef("p", "b")
    private val c = EpisodeRef("p", "c")

    @After
    fun tearDown() = db.close()

    @Test
    fun `play next goes first, play last goes last, and an episode is queued once`() =
        runTest {
            queue.playLast(a)
            queue.playLast(b)
            queue.playNext(c)
            assertEquals(listOf(c, a, b), queue.entries())
            queue.playLast(c) // already queued: it moves, it is not added twice
            assertEquals(listOf(a, b, c), queue.entries())
            assertEquals(listOf(0, 1, 2), queue.observe().first().map { it.position })
        }

    @Test
    fun `entries can be moved, removed, replaced and cleared`() =
        runTest {
            queue.replace(listOf(a, b, c, a))
            assertEquals(listOf(a, b, c), queue.entries())
            queue.move(from = 2, to = 0)
            assertEquals(listOf(c, a, b), queue.entries())
            queue.move(from = 5, to = 0) // out of range: nothing changes
            queue.remove(a)
            assertEquals(listOf(c, b), queue.entries())
            queue.clear()
            assertEquals(emptyList<EpisodeRef>(), queue.entries())
        }

    @Test
    fun `a playlist plays through ahead of what was queued, without losing it`() =
        runTest {
            queue.replace(listOf(a, b))
            queue.playNextAll(listOf(c, b, c))
            assertEquals(listOf(c, b, a), queue.entries())
        }

    @Test
    fun `popNext takes the head until the queue is empty`() =
        runTest {
            queue.replace(listOf(a, b))
            assertEquals(a, queue.popNext())
            assertEquals(b, queue.popNext())
            assertNull(queue.popNext())
        }
}
