package io.github.digster.sonic.core.feed

import io.github.digster.sonic.core.sync.Timestamps
import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonBool
import io.github.digster.sonic.core.sync.json.JsonNull
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.JsonValue
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

/**
 * Reads every feed in fixtures/feeds (and the live copies, when the live check
 * has been run) and compares the normalised output with the expected file,
 * byte for byte in canonical form. Runs on Android's own XML parser through
 * Robolectric, so the test exercises the code path the phone uses.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class FeedCorpusTest {
    private val corpus =
        File(System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set"), "fixtures/feeds")

    @Test
    fun `every corpus case gives its expected output`() {
        val failures = runCases(File(corpus, "cases"))
        assertTrue(failures.joinToString("\n\n"), failures.isEmpty())
    }

    @Test
    fun `every live copy gives the reference reader's output`() {
        val live = File(corpus, "live")
        assumeTrue("run `sonic-tools feeds live` to check real feeds", File(live, "manifest.json").isFile)
        val failures = runCases(live)
        assertTrue(failures.joinToString("\n\n") { it.take(2000) }, failures.isEmpty())
    }

    /** Returns one message per case whose output differs from the expected file. */
    private fun runCases(folder: File): List<String> {
        val manifest = StrictJsonParser.parse(File(folder, "manifest.json").readBytes()) as JsonObject
        val cases = manifest.array("cases")!!.map { it as JsonObject }
        assertTrue("no cases in $folder", cases.isNotEmpty())
        return cases.mapNotNull { case ->
            val name = case.string("name")!!
            val expected = File(folder, case.string("expected")!!).readText()
            val actual =
                CanonicalJson.write(
                    readToJson(File(folder, case.string("feed")!!).readBytes(), case.string("feedUrl")!!),
                )
            if (actual == expected) null else "$name differs:\n${firstDifference(expected, actual)}"
        }
    }

    private fun firstDifference(
        expected: String,
        actual: String,
    ): String {
        val a = expected.lines()
        val b = actual.lines()
        val line = a.indices.firstOrNull { it >= b.size || a[it] != b[it] } ?: b.size
        return "line ${line + 1}\n  expected: ${a.getOrNull(line)}\n  actual:   ${b.getOrNull(line)}"
    }

    @Test
    fun `a corpus case read twice gives the same output`() {
        val data = File(corpus, "cases/typical.xml").readBytes()
        assertEquals(
            CanonicalJson.write(readToJson(data, "https://feeds.example.com/typical.xml")),
            CanonicalJson.write(readToJson(data, "https://feeds.example.com/typical.xml")),
        )
    }

    companion object {
        private fun text(value: String?): JsonValue = value?.let(::JsonString) ?: JsonNull

        private fun number(value: Long?): JsonValue = value?.let(JsonNumber::of) ?: JsonNull

        private fun flag(value: Boolean?): JsonValue = value?.let(::JsonBool) ?: JsonNull

        /** The normalised form of fixtures/feeds/normalised.schema.json. */
        fun readToJson(
            data: ByteArray,
            feedUrl: String,
        ): JsonObject {
            val feed =
                try {
                    FeedReader.read(data, feedUrl)
                } catch (error: FeedReadException) {
                    return JsonObject(mapOf("error" to JsonString(error.kind)))
                }
            val show =
                mapOf(
                    "id" to JsonString(feed.id.value),
                    "podcastGuid" to text(feed.podcastGuid),
                    "title" to text(feed.title),
                    "author" to text(feed.author),
                    "description" to text(feed.description),
                    "link" to text(feed.link),
                    "imageUrl" to text(feed.imageUrl),
                    "language" to text(feed.language),
                    "explicit" to flag(feed.explicit),
                    "type" to text(feed.type),
                    "newFeedUrl" to text(feed.newFeedUrl),
                    "people" to people(feed.people),
                    "funding" to funding(feed.funding),
                    "podroll" to
                        JsonArray(
                            feed.podroll.map {
                                JsonObject(mapOf("feedUrl" to JsonString(it.feedUrl), "title" to text(it.title)))
                            },
                        ),
                )
            val items =
                feed.items.map { item ->
                    JsonObject(
                        mapOf(
                            "key" to JsonString(item.key),
                            "guid" to text(item.guid),
                            "title" to text(item.title),
                            "publishedAt" to text(item.publishedAt?.let(Timestamps::format)),
                            "enclosure" to
                                (
                                    item.enclosure?.let {
                                        JsonObject(
                                            mapOf(
                                                "url" to JsonString(it.url),
                                                "type" to text(it.type),
                                                "length" to number(it.length),
                                            ),
                                        )
                                    } ?: JsonNull
                                ),
                            "durationSec" to number(item.durationSec),
                            "season" to number(item.season),
                            "episode" to number(item.episode),
                            "episodeType" to text(item.episodeType),
                            "explicit" to flag(item.explicit),
                            "link" to text(item.link),
                            "imageUrl" to text(item.imageUrl),
                            "description" to text(item.description),
                            "chaptersUrl" to text(item.chaptersUrl),
                            "transcripts" to
                                JsonArray(
                                    item.transcripts.map {
                                        JsonObject(
                                            mapOf(
                                                "url" to JsonString(it.url),
                                                "type" to text(it.type),
                                                "language" to text(it.language),
                                                "rel" to text(it.rel),
                                            ),
                                        )
                                    },
                                ),
                            "people" to people(item.people),
                            "funding" to funding(item.funding),
                        ),
                    )
                }
            val skipped =
                feed.skipped.map {
                    JsonObject(
                        mapOf(
                            "index" to JsonNumber.of(it.index),
                            "reason" to JsonString(it.reason),
                        ),
                    )
                }
            return JsonObject(
                mapOf(
                    "feed" to JsonObject(show),
                    "items" to JsonArray(items),
                    "skipped" to JsonArray(skipped),
                ),
            )
        }

        private fun people(people: List<Person>) =
            JsonArray(
                people.map {
                    JsonObject(
                        mapOf(
                            "name" to JsonString(it.name),
                            "role" to JsonString(it.role),
                            "link" to text(it.link),
                            "imageUrl" to text(it.imageUrl),
                        ),
                    )
                },
            )

        private fun funding(funding: List<Funding>) =
            JsonArray(funding.map { JsonObject(mapOf("url" to JsonString(it.url), "text" to text(it.text))) })
    }
}
