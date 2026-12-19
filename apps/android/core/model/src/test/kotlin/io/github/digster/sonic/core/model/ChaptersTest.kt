package io.github.digster.sonic.core.model

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ChaptersTest {
    private val chapters =
        listOf(
            Chapter(0, "Intro"),
            Chapter(60_000, "Interview"),
            Chapter(600_000, "Wrap"),
        )

    @Test
    fun `the chapter playing is the last one started`() {
        assertEquals(0, Chapters.indexAt(chapters, 0))
        assertEquals(1, Chapters.indexAt(chapters, 60_000))
        assertEquals(1, Chapters.indexAt(chapters, 599_999))
        assertEquals(2, Chapters.indexAt(chapters, 3_600_000))
        assertNull(Chapters.indexAt(listOf(Chapter(5_000, "Late start")), 1_000))
        assertNull(Chapters.indexAt(emptyList(), 1_000))
    }

    @Test
    fun `a chapter ends where the next starts, the last where the episode does`() {
        assertEquals(60_000L, Chapters.endOf(chapters, 0, 1_800_000))
        assertEquals(1_800_000L, Chapters.endOf(chapters, 2, 1_800_000))
        assertNull(Chapters.endOf(chapters, 2, null))
    }

    @Test
    fun `next goes to the following start, and there is none in the last chapter`() {
        assertEquals(60_000L, Chapters.nextStart(chapters, 0))
        assertEquals(600_000L, Chapters.nextStart(chapters, 60_000))
        assertNull(Chapters.nextStart(chapters, 700_000))
    }

    @Test
    fun `previous restarts the chapter unless it has only just begun`() {
        assertEquals(60_000L, Chapters.previousStart(chapters, 90_000)) // well in: back to its start
        assertEquals(0L, Chapters.previousStart(chapters, 61_000)) // just begun: the one before
        assertEquals(0L, Chapters.previousStart(chapters, 1_000)) // the first has none before
    }

    @Test
    fun `a publisher's list is sorted, deduplicated and has nothing before zero`() {
        val messy =
            listOf(Chapter(60_000, "B"), Chapter(-5, "Bad"), Chapter(0, "A"), Chapter(60_000, "B again"))
        assertEquals(listOf("A", "B"), Chapters.tidy(messy).map { it.title })
    }
}
