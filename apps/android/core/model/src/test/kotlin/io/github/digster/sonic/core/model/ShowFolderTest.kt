package io.github.digster.sonic.core.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Every case in fixtures/show-folders; the Mac runs the same ones. */
class ShowFolderTest {
    @Test
    fun `every shared case`() {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val cases =
            Json
                .parseToJsonElement(File(root, "fixtures/show-folders/cases.json").readText())
                .jsonObject
                .getValue("cases")
                .jsonArray
                .map { it.jsonObject }
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val name = case.getValue("name").jsonPrimitive.content
            val existing = case.getValue("existing").jsonArray.map { it.jsonPrimitive.content }
            val folder = ShowFolder.named(case.getValue("typed").jsonPrimitive.content, existing)
            assertEquals(name, case.getValue("folder").jsonPrimitive.contentOrNull, folder)
        }
    }
}
