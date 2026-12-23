package io.github.digster.sonic.core.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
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

/** Every case in fixtures/clips; the Mac runs the same ones. */
class ClipTest {
    private fun cases(kind: String): List<JsonObject> {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val file = Json.parseToJsonElement(File(root, "fixtures/clips/cases.json").readText()).jsonObject
        return file
            .getValue(kind)
            .jsonArray
            .map { it.jsonObject }
            .also { assertTrue(it.isNotEmpty()) }
    }

    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.contentOrNull

    private fun JsonObject.sec(key: String) = getValue(key).jsonPrimitive.long

    private fun JsonObject.secOrNull(key: String) = getValue(key).jsonPrimitive.longOrNull

    @Test
    fun `every proposed clip`() {
        for (case in cases("proposed")) {
            val clip = Clip.proposed(case.sec("momentSec"), case.secOrNull("durationSec"))
            assertEquals(case.text("name"), Clip(case.sec("startSec"), case.sec("endSec")), clip)
        }
    }

    @Test
    fun `every moved end`() {
        for (case in cases("moved")) {
            val clip = Clip(case.sec("startSec"), case.sec("endSec"))
            val duration = case.secOrNull("durationSec")
            val to = case.sec("toSec")
            val moved = if (case.text("edge") == "start") clip.startingAt(to, duration) else clip.endingAt(to, duration)
            assertEquals(case.text("name"), Clip(case.sec("newStartSec"), case.sec("newEndSec")), moved)
        }
    }

    @Test
    fun `every file name`() {
        for (case in cases("names")) {
            val start = case.sec("startSec")
            assertEquals(case.text("name"), case.text("file"), Clip(start, start + 30).fileName(case.text("title")))
        }
    }
}
