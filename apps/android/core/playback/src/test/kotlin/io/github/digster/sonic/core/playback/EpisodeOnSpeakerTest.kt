package io.github.digster.sonic.core.playback

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** When the phone lets go of a speaker that another device plays on. */
class EpisodeOnSpeakerTest {
    private val episode = EpisodeOnSpeaker("phone")

    private fun load(id: String = "a") {
        episode.loading(id)
        episode.loaded()
    }

    @Test
    fun `its own episode stays its own`() {
        load()
        assertFalse(episode.hears("a", "phone"))
        assertFalse(episode.hears("a", null)) // a speaker that says nothing of the note
        assertFalse(episode.isTaken)
    }

    @Test
    fun `the same episode under another name is another's, and that is told once`() {
        load()
        assertTrue(episode.hears("a", "mac"))
        assertFalse(episode.hears("a", "mac"))
        assertFalse(episode.hears("a", "phone"))
        assertTrue(episode.isTaken)
    }

    @Test
    fun `another episode is another's, with a note or without`() {
        load()
        assertTrue(episode.hears("b", "mac"))
        load()
        assertTrue(episode.hears("https://example.com/song.mp3", null))
    }

    @Test
    fun `what was there before its own arrives says nothing`() {
        assertFalse(episode.hears("b", "mac"))
        episode.loading("a")
        assertFalse(episode.hears("b", "mac"))
        episode.loaded()
        assertFalse(episode.hears(null, null))
        assertFalse(episode.isTaken)
    }

    @Test
    fun `it can have the speaker back`() {
        load()
        episode.hears("a", "mac")
        load()
        assertFalse(episode.isTaken)
        assertFalse(episode.hears("a", "phone"))
    }

    /** The Mac reads and writes the same field (`OwnerNote` in SonicCast). */
    @Test
    fun `the note's name is the Mac's too`() {
        assertEquals("sonicOwner", EpisodeOnSpeaker.NOTE)
        val mac = java.io.File(System.getProperty("sonic.repoRoot")!!, MAC).readText()
        assertTrue("static let key = \"${EpisodeOnSpeaker.NOTE}\"" in mac)
    }

    private companion object {
        const val MAC = "apps/apple/SonicKit/Sources/SonicCast/CastStatus.swift"
    }
}
