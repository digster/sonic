package io.github.digster.sonic.core.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.longOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Every case in fixtures/digests; the Mac runs the same ones. */
class EpisodeDigestTest {
    private fun cases(kind: String): List<JsonObject> {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val file = Json.parseToJsonElement(File(root, "fixtures/digests/cases.json").readText()).jsonObject
        return file.objects(kind).also { assertTrue(it.isNotEmpty()) }
    }

    private fun JsonObject.objects(key: String) = getValue(key).jsonArray.map { it.jsonObject }

    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.contentOrNull

    private fun JsonObject.number(key: String) = getValue(key).jsonPrimitive.long

    private fun JsonObject.numberOrNull(key: String) = getValue(key).jsonPrimitive.longOrNull

    @Test
    fun `every shared case of fits`() {
        for (case in cases("fits")) {
            val fits = EpisodeDigest(case.number("audioMs")).fits(case.numberOrNull("durationMs"))
            assertEquals(case.text("name"), case.getValue("fits").jsonPrimitive.boolean, fits)
        }
    }

    @Test
    fun `every shared case of skips`() {
        for (case in cases("skips")) {
            val skips =
                ChapterSkips
                    .of(
                        case.getValue("rules").jsonArray.map { it.jsonPrimitive.content },
                        case.objects("chapters").map { Chapter(it.number("startMs"), it.text("title")) },
                    ).adding(
                        case.objects("ads").map { EpisodeDigest.Ad(it.number("startMs"), it.number("endMs")) },
                        case.number("durationMs"),
                    )
            val expected =
                case.objects("ranges").map { ChapterSkips.Range(it.number("startMs"), it.numberOrNull("endMs")) }
            assertEquals(case.text("name"), expected, skips.ranges)
        }
    }

    @Test
    fun `an ad holds its start and not its end`() {
        val digest = EpisodeDigest(60_000, ads = listOf(EpisodeDigest.Ad(1_000, 2_000)))
        assertNull(digest.adAt(999))
        assertNotNull(digest.adAt(1_000))
        assertNotNull(digest.adAt(1_999))
        assertNull(digest.adAt(2_000))
    }
}
