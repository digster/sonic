package io.github.digster.sonic.core.data.transcripts

import io.github.digster.sonic.core.feed.Transcript
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Every case in fixtures/transcripts; the Mac runs the same ones. */
class TranscriptReaderTest {
    private fun cases(file: String): List<JsonObject> {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val parsed = StrictJsonParser.parse(File(root, "fixtures/transcripts/$file").readBytes()) as JsonObject
        return parsed.array("cases")!!.map { it as JsonObject }.also { assertTrue(it.isNotEmpty()) }
    }

    @Test
    fun `which file is read`() {
        for (case in cases("choice.json")) {
            val transcripts =
                case.array("transcripts")!!.map { it as JsonObject }.map {
                    Transcript(it.string("url")!!, it.string("type"), language = null, rel = null)
                }
            assertEquals(case.string("name"), case.string("url"), TranscriptReader.choose(transcripts))
        }
    }

    @Test
    fun `what a file says`() {
        for (case in cases("cases.json")) {
            val expected =
                case.array("paragraphs")?.map { it as JsonObject }?.map {
                    TranscriptParagraph(
                        (it["startMs"] as? JsonNumber)?.double?.toLong(),
                        it.string("speaker"),
                        it.string("text")!!,
                    )
                }
            assertEquals(case.string("name"), expected, TranscriptReader.read(case.string("text")!!))
        }
    }
}
