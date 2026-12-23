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
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Every case in fixtures/chapter-skips; the Mac runs the same ones. */
class ChapterSkipsTest {
    private fun cases(kind: String): List<JsonObject> {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val file = Json.parseToJsonElement(File(root, "fixtures/chapter-skips/cases.json").readText()).jsonObject
        return file.objects(kind).also { assertTrue(it.isNotEmpty()) }
    }

    private fun JsonObject.objects(key: String) = getValue(key).jsonArray.map { it.jsonObject }

    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.contentOrNull

    private fun JsonObject.number(key: String) = getValue(key).jsonPrimitive.long

    @Test
    fun `every shared case of matches`() {
        for (case in cases("matches")) {
            val matches = ChapterSkips.matches(case.text("rule")!!, case.text("title"))
            assertEquals(case.text("name"), case.getValue("matches").jsonPrimitive.boolean, matches)
        }
    }

    @Test
    fun `every shared case of skips`() {
        for (case in cases("skips")) {
            val skips =
                ChapterSkips.of(
                    case.getValue("rules").jsonArray.map { it.jsonPrimitive.content },
                    case.objects("chapters").map { Chapter(it.number("startMs"), it.text("title")) },
                )
            val expected =
                case.objects("ranges").map {
                    ChapterSkips.Range(it.number("startMs"), it.getValue("endMs").jsonPrimitive.longOrNull)
                }
            assertEquals(case.text("name"), expected, skips.ranges)
            for (place in case.objects("inside")) {
                val inside = place.getValue("inside").jsonPrimitive.boolean
                assertEquals(case.text("name"), inside, skips.at(place.number("at")) != null)
            }
            for (start in case.objects("starts")) {
                assertEquals(case.text("name"), start.number("start"), skips.start(start.number("at")))
            }
        }
    }
}
