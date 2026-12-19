package io.github.digster.sonic.core.sync

import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonBool
import io.github.digster.sonic.core.sync.json.JsonNull
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonValue
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Runs every fixture in schema/fixtures, the same ones the Python reference in
 * tools/ runs, so the two implementations cannot drift apart.
 */
class ContractFixturesTest {
    private val fixtures =
        File(System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set"), "schema/fixtures")

    private fun json(file: File): JsonObject = StrictJsonParser.parse(file.readBytes()) as JsonObject

    private fun JsonObject.entries(name: String): List<JsonObject> = array(name)!!.map { it as JsonObject }

    @Test
    fun `validity fixtures give their outcome, layer and canonical flag`() {
        val manifest = json(File(fixtures, "files/manifest.json")).entries("fixtures")
        assertTrue(manifest.size >= 40)
        val failures =
            manifest.mapNotNull { entry ->
                val file = entry.string("file")!!
                val result =
                    Validator.validate(
                        Kind.fromWireName(entry.string("kind")!!),
                        File(fixtures, "files/$file").readBytes(),
                        checkCanonical = true,
                    )
                val want = entry.string("expect")!!.uppercase()
                val problems =
                    buildList {
                        if (result.outcome.name != want) add("outcome ${result.outcome} (${result.errors})")
                        entry.string("layer")?.let {
                            if (result.layer?.name !=
                                it.uppercase()
                            ) {
                                add("layer ${result.layer} (${result.errors})")
                            }
                        }
                        (entry["canonical"] as? JsonBool)?.let {
                            if (result.canonical !=
                                it.value
                            ) {
                                add("canonical ${result.canonical}")
                            }
                        }
                    }
                if (problems.isEmpty()) null else "$file: $problems"
            }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    @Test
    fun `every validity fixture is listed`() {
        val listed = json(File(fixtures, "files/manifest.json")).entries("fixtures").map { it.string("file")!! }.toSet()
        val root = File(fixtures, "files")
        val onDisk =
            root
                .walkTopDown()
                .filter { it.isFile && it.name != "manifest.json" }
                .map { it.relativeTo(root).path }
                .toSet()
        assertEquals(onDisk, listed)
    }

    @Test
    fun `canonical fixtures are written byte for byte`() {
        val cases = json(File(fixtures, "canonical/manifest.json")).entries("cases")
        for (case in cases) {
            val kind = Kind.fromWireName(case.string("kind")!!)
            val input = File(fixtures, "canonical/${case.string("input")}").readBytes()
            val expected = File(fixtures, "canonical/${case.string("expected")}").readBytes()
            val written = Normalise.write(kind, StrictJsonParser.parse(input) as JsonObject).toByteArray()
            assertArrayEquals(case.string("expected"), expected, written)
            val again = Normalise.write(kind, StrictJsonParser.parse(expected) as JsonObject).toByteArray()
            assertArrayEquals("${case.string("expected")} rewritten", expected, again)
            val result = Validator.validate(kind, expected, checkCanonical = true)
            assertEquals(case.string("expected"), Outcome.VALID to true, result.outcome to result.canonical)
        }
    }

    private fun mergeCases(): List<Pair<String, JsonObject>> =
        json(File(fixtures, "merge/manifest.json")).array("cases")!!.map { name ->
            val file = (name as io.github.digster.sonic.core.sync.json.JsonString).value
            file to json(File(fixtures, "merge/$file"))
        }

    private fun JsonObject.side(name: String): JsonObject? = this[name].takeUnless { it == JsonNull } as JsonObject?

    @Test
    fun `merge fixtures give their document, upload flag and guard`() {
        val cases = mergeCases()
        assertTrue(cases.size >= 20)
        for ((name, case) in cases) {
            val kind = Kind.fromWireName(case.string("kind")!!)
            for (side in listOf("local", "remote")) {
                case
                    .side(
                        side,
                    )?.let { assertEquals("$name $side is valid", Outcome.VALID, Validator.validate(kind, it).outcome) }
            }
            val result =
                Merge.merge(
                    kind,
                    case.side("local"),
                    case.side("remote"),
                    Timestamps.parse(case.string("now")!!),
                    if (case.string("mode") == "first-connect") MergeMode.FIRST_CONNECT else MergeMode.SYNC,
                )
            val expected = case["expected"] as JsonObject
            assertEquals(
                name,
                Normalise.write(kind, expected["document"] as JsonObject),
                CanonicalJson.write(result.document),
            )
            assertEquals("$name upload", (expected["uploadNeeded"] as JsonBool).value, result.uploadNeeded)
            assertEquals("$name guard", expected.string("guard"), result.guard?.wireName)
        }
    }

    @Test
    fun `in sync mode the merged records do not depend on which side is local`() {
        for ((name, case) in mergeCases()) {
            val local = case.side("local") ?: continue
            val remote = case.side("remote") ?: continue
            if (case.string("mode") != "sync") continue
            val kind = Kind.fromWireName(case.string("kind")!!)
            val now = Timestamps.parse(case.string("now")!!)

            fun records(document: JsonObject): Map<String, JsonValue> =
                document.members.filterKeys {
                    it !=
                        "futureTopLevel"
                }
            assertEquals(
                name,
                records(Merge.merge(kind, local, remote, now).document),
                records(Merge.merge(kind, remote, local, now).document),
            )
        }
    }

    @Test
    fun `an absent side merges like an empty one`() {
        val result = Merge.merge(Kind.SUBSCRIPTIONS, null, null, Timestamps.parse("2026-12-19T12:00:00Z"))
        assertEquals(
            JsonObject(mapOf("podcasts" to JsonArray(emptyList()), "removed" to JsonArray(emptyList()))),
            result.document.without(setOf("schemaVersion")),
        )
        assertTrue(result.uploadNeeded)
    }
}
