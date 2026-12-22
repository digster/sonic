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
import java.time.ZoneId

/** Every case in fixtures/bookmarks; the Mac runs the same ones. */
class BookmarkedEpisodesTest {
    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.contentOrNull

    private fun JsonObject.texts(key: String) = getValue(key).jsonArray.map { it.jsonPrimitive.content }

    @Test
    fun `every shared case`() {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val cases =
            Json
                .parseToJsonElement(File(root, "fixtures/bookmarks/cases.json").readText())
                .jsonObject
                .getValue("cases")
                .jsonArray
                .map { it.jsonObject }
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val bookmarks =
                case.getValue("bookmarks").jsonArray.map { it.jsonObject }.map {
                    BookmarkSummary(
                        id = it.text("id")!!,
                        episode = EpisodeRef(it.text("podcastId")!!, it.text("episodeGuid")!!),
                        positionSec = it.getValue("positionSec").jsonPrimitive.long,
                        note = it.text("note"),
                        madeAt = it.getValue("madeAt").jsonPrimitive.long,
                        title = it.text("title"),
                        showTitle = it.text("showTitle"),
                        publishedAt = it.getValue("publishedAt").jsonPrimitive.longOrNull,
                    )
                }
            val episodes = BookmarkedEpisodes.of(bookmarks)
            val name = case.text("name")
            assertEquals(name, case.texts("order"), episodes.flatMap { it.bookmarks }.map { it.id })
            val markdown = BookmarkedEpisodes.markdown(episodes, ZoneId.of(case.text("timeZone")))
            assertEquals(name, case.texts("markdown").joinToString("") { "$it\n" }, markdown)
        }
    }
}
