package io.github.digster.sonic.core.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Every case in fixtures/library-search; the Mac runs the same ones. */
class SearchTermsTest {
    @Test
    fun `every shared case`() {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val file = File(root, "fixtures/library-search/cases.json")
        val cases =
            Json
                .parseToJsonElement(file.readText())
                .jsonObject
                .getValue("cases")
                .jsonArray
        assertTrue(cases.isNotEmpty())
        val wrong =
            cases.map { it.jsonObject }.filter { case ->
                val fields =
                    case.getValue("fields").jsonArray.map { if (it is JsonNull) null else it.jsonPrimitive.content }
                val terms = SearchTerms.of(case.getValue("query").jsonPrimitive.content)
                terms.matches(*fields.toTypedArray()) != case.getValue("matches").jsonPrimitive.boolean
            }
        assertEquals(emptyList<String>(), wrong.map { it.getValue("name").jsonPrimitive.content })
    }

    @Test
    fun `only a query with no words is empty`() {
        assertTrue(SearchTerms.of(" ’ - ").isEmpty)
        assertEquals(false, SearchTerms.of("a").isEmpty)
    }
}
