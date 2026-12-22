package io.github.digster.sonic.core.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.longOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Every case in fixtures/show-skips; the Mac runs the same ones. */
class EpisodeTrimTest {
    private fun JsonObject.seconds(name: String): Long? = getValue(name).jsonPrimitive.longOrNull

    @Test
    fun `every shared case`() {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val file = File(root, "fixtures/show-skips/cases.json")
        val cases =
            Json
                .parseToJsonElement(file.readText())
                .jsonObject
                .getValue("cases")
                .jsonArray
        assertTrue(cases.isNotEmpty())
        cases.map { it.jsonObject }.forEach { case ->
            val name = case.getValue("name").jsonPrimitive.content
            val trim = EpisodeTrim((case.seconds("introSec") ?: 0).toInt(), (case.seconds("outroSec") ?: 0).toInt())
            val duration = case.seconds("durationSec")
            assertEquals(name, case.seconds("introEnd"), trim.introEnd(duration))
            assertEquals(name, case.seconds("outroStart"), trim.outroStart(duration))
            case.getValue("starts").jsonArray.map { it.jsonObject }.forEach {
                val left = it.getValue("left").jsonPrimitive.long
                assertEquals("$name, left at $left", it.seconds("start"), trim.start(left, duration))
            }
        }
    }
}
