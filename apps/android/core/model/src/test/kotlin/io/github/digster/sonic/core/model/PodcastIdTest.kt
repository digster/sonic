package io.github.digster.sonic.core.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Runs the shared show-id vectors in schema/fixtures/ids, the same ones sonic-tools runs. */
class PodcastIdTest {
    private val vectors =
        run {
            val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
            val file = File(root, "schema/fixtures/ids/podcast-id.json")
            Json
                .parseToJsonElement(file.readText())
                .jsonObject
                .getValue("vectors")
                .jsonArray
        }

    @Test
    fun `every shared vector gives its id`() {
        assertTrue("no vectors found", vectors.isNotEmpty())
        for (vector in vectors) {
            val fields = vector.jsonObject
            val feedUrl = fields.getValue("feedUrl").jsonPrimitive.content
            val feedGuid = fields["feedGuid"]?.jsonPrimitive?.content
            val expected = fields.getValue("id").jsonPrimitive.content
            val description = fields.getValue("description").jsonPrimitive.content
            assertEquals(description, expected, PodcastId.of(feedUrl, feedGuid).value)
        }
    }

    @Test
    fun `seed strips the scheme and trailing slashes only`() {
        assertEquals("Example.com/Feed?x=1", PodcastId.seed(" https://Example.com/Feed?x=1// "))
    }
}
