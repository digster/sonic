package io.github.digster.sonic.core.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Every case in fixtures/sharing; the Mac runs the same ones. */
class SharedEpisodeTest {
    @Test
    fun `every shared case`() {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val file = Json.parseToJsonElement(File(root, "fixtures/sharing/cases.json").readText()).jsonObject
        val cases = file.getValue("cases").jsonArray.map { it.jsonObject }
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            fun text(key: String) = case.getValue(key).jsonPrimitive.contentOrNull
            val at = case.getValue("positionSec").jsonPrimitive.longOrNull
            val shared = SharedEpisode.of(text("title"), text("show"), text("page"), text("showPage"), at)
            assertEquals(text("name"), text("text") to text("link"), shared?.text to shared?.link)
        }
    }

    @Test
    fun `a message is the text over the link`() {
        assertEquals("Rye\nhttps://example.com", SharedEpisode("Rye", "https://example.com").message)
        assertEquals("Rye", SharedEpisode("Rye", null).message)
    }
}
