package io.github.digster.sonic.core.data.opml

import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.util.Locale

/** Every case in fixtures/opml-export; the Mac runs the same ones. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class OpmlExportTest {
    private val language = Locale.getDefault()

    @After
    fun tearDown() = Locale.setDefault(language)

    private class Case(
        json: JsonObject,
    ) {
        val name = json.string("name")!!
        val madeAt = (json["madeAt"] as JsonNumber).double.toLong()
        val shows =
            json.array("shows")!!.map { it as JsonObject }.map {
                OpmlShow(it.string("feedUrl")!!, it.string("title"), it.string("link"), it.string("folder"))
            }
        val opml = json.array("opml")!!.joinToString("") { "${(it as JsonString).value}\n" }
    }

    private fun cases(): List<Case> {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val parsed = StrictJsonParser.parse(File(root, "fixtures/opml-export/cases.json").readBytes()) as JsonObject
        return parsed.array("cases")!!.map { Case(it as JsonObject) }.also { assertTrue(it.isNotEmpty()) }
    }

    @Test
    fun `every shared case, in whatever order the shows come`() {
        for (case in cases()) {
            assertEquals(case.name, case.opml, Opml.write(case.shows, case.madeAt))
            assertEquals(case.name, case.opml, Opml.write(case.shows.reversed(), case.madeAt))
        }
    }

    @Test
    fun `the language of the phone changes nothing`() {
        Locale.setDefault(Locale.forLanguageTag("ar-EG-u-nu-arab"))
        for (case in cases()) assertEquals(case.name, case.opml, Opml.write(case.shows, case.madeAt))
    }

    @Test
    fun `what is written, Sonic reads back`() {
        for (case in cases()) {
            val outlines = Opml.read(Opml.write(case.shows, case.madeAt).toByteArray())
            assertEquals(case.name, case.shows.map { it.feedUrl }.sorted(), outlines.map { it.feedUrl }.sorted())
            assertTrue(case.name, outlines.all { it.title != null })
        }
    }

    /** JSON in the shared cases cannot hold one, and Swift's strings cannot either. */
    @Test
    fun `half a surrogate pair is left out`() {
        val opml = Opml.write(listOf(OpmlShow("https://example.com/1", "A\uD83C day\uDFA7", null, null)), 0)
        assertEquals("A day", Opml.read(opml.toByteArray()).single().title)
    }
}
