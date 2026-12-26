package io.github.digster.sonic.core.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Every case in fixtures/library-sort; the Mac runs the same ones. */
class LibrarySortTest {
    private fun key(item: JsonObject) =
        LibrarySortKey(
            id = item.getValue("id").jsonPrimitive.content,
            name = item.getValue("name").jsonPrimitive.content,
            addedAt = item.getValue("addedAt").jsonPrimitive.longOrNull,
            usedAt = item.getValue("usedAt").jsonPrimitive.longOrNull,
            updatedAt = item["updatedAt"]?.jsonPrimitive?.longOrNull,
        )

    @Test
    fun `every shared case, however the items come`() {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val cases =
            Json
                .parseToJsonElement(File(root, "fixtures/library-sort/cases.json").readText())
                .jsonObject
                .getValue("cases")
                .jsonArray
                .map { it.jsonObject }
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val name = case.getValue("name").jsonPrimitive.content
            val order =
                LibraryOrder.valueOf(
                    case
                        .getValue("order")
                        .jsonPrimitive.content
                        .uppercase(),
                )
            val sort = LibrarySort(order, case.getValue("reversed").jsonPrimitive.boolean)
            val items = case.getValue("items").jsonArray.map { key(it.jsonObject) }
            val expected = case.getValue("sorted").jsonArray.map { it.jsonPrimitive.content }
            assertEquals(name, expected, sort.sorted(items) { it }.map { it.id })
            assertEquals("$name, from behind", expected, sort.sorted(items.reversed()) { it }.map { it.id })
        }
    }

    @Test
    fun `it begins with recents, the latest first`() {
        assertEquals(LibrarySort(LibraryOrder.RECENTS, reversed = false), LibrarySort())
        assertFalse(LibrarySort().ascending)
    }

    @Test
    fun `choosing the chosen order turns it round, and another starts its own way`() {
        val turned = LibrarySort().choosing(LibraryOrder.RECENTS)
        assertEquals(LibrarySort(LibraryOrder.RECENTS, reversed = true), turned)
        assertTrue(turned.ascending)
        assertEquals(LibrarySort(), turned.choosing(LibraryOrder.RECENTS))
        assertEquals(LibrarySort(LibraryOrder.ALPHABETICAL), turned.choosing(LibraryOrder.ALPHABETICAL))
        assertTrue(LibrarySort(LibraryOrder.ALPHABETICAL).ascending)
        assertFalse(LibrarySort(LibraryOrder.ALPHABETICAL, reversed = true).ascending)
    }
}
