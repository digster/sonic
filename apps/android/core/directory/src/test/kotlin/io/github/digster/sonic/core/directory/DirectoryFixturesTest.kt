package io.github.digster.sonic.core.directory

import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonNull
import io.github.digster.sonic.core.sync.json.JsonNumber
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.JsonValue
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Every case in fixtures/directory: the directory's answers (byte for byte in
 * canonical form), pasted text and Spotify pages. The Python reference and the
 * Mac run the same cases.
 */
class DirectoryFixturesTest {
    private val root =
        File(System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set"), "fixtures/directory")

    private fun cases(path: String): List<JsonObject> {
        val manifest = StrictJsonParser.parse(File(root, path).readBytes()) as JsonObject
        return manifest.array("cases")!!.map { it as JsonObject }
    }

    private fun text(value: String?): JsonValue = value?.let(::JsonString) ?: JsonNull

    private fun obj(vararg members: Pair<String, JsonValue>) = JsonObject(linkedMapOf(*members))

    // ---------------------------------------------------------------- the directory

    /** The reader's output in the fixtures' JSON shape. */
    private fun json(bytes: ByteArray): JsonValue {
        val shows =
            try {
                DirectoryAnswer.read(bytes)
            } catch (error: DirectoryReadException) {
                return obj("error" to JsonString(error.kind))
            }
        return obj(
            "shows" to
                JsonArray(
                    shows.map { show ->
                        obj(
                            "id" to JsonNumber.of(show.id),
                            "feedUrl" to JsonString(show.feedUrl),
                            "title" to text(show.title),
                            "author" to text(show.author),
                            "artworkUrl" to text(show.artworkUrl),
                            "episodeCount" to (show.episodeCount?.let(JsonNumber::of) ?: JsonNull),
                            "genre" to text(show.genre),
                        )
                    },
                ),
        )
    }

    @Test
    fun `every directory answer gives its expected output`() {
        val cases = cases("itunes/manifest.json")
        assertTrue(cases.size >= 11)
        val failures =
            cases.mapNotNull { case ->
                val expected = File(root, "itunes/" + case.string("expected")!!).readText()
                val actual = CanonicalJson.write(json(File(root, "itunes/" + case.string("response")!!).readBytes()))
                if (actual == expected) null else "${case.string("name")}:\n$actual"
            }
        assertTrue(failures.joinToString("\n\n"), failures.isEmpty())
    }

    // ---------------------------------------------------------------- pasted text

    private fun json(input: SearchInput): JsonObject =
        when (input) {
            SearchInput.Empty -> {
                obj("kind" to JsonString("empty"))
            }

            is SearchInput.Terms -> {
                obj("kind" to JsonString("terms"), "text" to JsonString(input.text))
            }

            is SearchInput.Feed -> {
                obj("kind" to JsonString("feed"), "url" to JsonString(input.url))
            }

            is SearchInput.Apple -> {
                obj("kind" to JsonString("apple"), "id" to JsonNumber.of(input.id))
            }

            is SearchInput.SpotifyShow -> {
                obj("kind" to JsonString("spotify-show"), "id" to JsonString(input.id))
            }

            is SearchInput.SpotifyEpisode -> {
                obj("kind" to JsonString("spotify-episode"), "id" to JsonString(input.id))
            }

            is SearchInput.Unsupported -> {
                obj(
                    "kind" to JsonString("unsupported"),
                    "service" to text(input.service?.key),
                )
            }
        }

    @Test
    fun `every pasted text is read as the fixture says`() {
        val cases = cases("links.json")
        assertTrue(cases.size >= 65)
        val failures =
            cases.mapNotNull { case ->
                val input = case.string("input")!!
                val expected = case["expected"] as JsonObject
                val actual = json(SearchInput.classify(input))
                if (actual == expected) null else "${input.escaped()}: expected $expected, got $actual"
            }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
        val kinds = cases.map { (it["expected"] as JsonObject).string("kind") }.toSet()
        assertEquals(setOf("empty", "terms", "feed", "apple", "spotify-show", "spotify-episode", "unsupported"), kinds)
    }

    private fun String.escaped() =
        map {
            if (it.code in
                0x20..0x7E
            ) {
                "$it"
            } else {
                "\\u%04X".format(it.code)
            }
        }.joinToString("")

    // ---------------------------------------------------------------- Spotify pages

    @Test
    fun `every Spotify page names the fixture's show`() {
        val cases = cases("spotify/manifest.json")
        assertTrue(cases.size >= 13)
        val failures =
            cases.mapNotNull { case ->
                val html = File(root, "spotify/" + case.string("page")!!).readText()
                val link = SpotifyPage.Link.entries.single { it.key == case.string("link") }
                val actual =
                    SpotifyPage.read(html, link)?.let {
                        obj(
                            "title" to JsonString(it.title),
                            "publisher" to text(it.publisher),
                        )
                    }
                        ?: obj("error" to JsonString("no-show"))
                if (actual == case["expected"]) null else "${case.string("name")}: got $actual"
            }
        assertTrue(failures.joinToString("\n"), failures.isEmpty())
    }

    @Test
    fun `every case file is listed`() {
        val itunes = cases("itunes/manifest.json").flatMap { listOf(it.string("response")!!, it.string("expected")!!) }
        assertEquals(File(root, "itunes").list()!!.toSet() - "manifest.json", itunes.toSet())
        val pages = cases("spotify/manifest.json").map { it.string("page")!! }
        assertEquals(File(root, "spotify").list()!!.toSet() - "manifest.json", pages.toSet())
    }
}
