package io.github.digster.sonic.core.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlinx.serialization.json.longOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Every case in fixtures/episode-search; the Mac runs the same ones. */
class EpisodeSearchTest {
    private val file: JsonObject by lazy {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        Json.parseToJsonElement(File(root, "fixtures/episode-search/cases.json").readText()).jsonObject
    }

    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.content

    private fun JsonObject.textOrNull(key: String) = getValue(key).jsonPrimitive.contentOrNull

    private fun JsonObject.objects(key: String) = getValue(key).jsonArray.map { it.jsonObject }

    private fun JsonObject.texts(key: String) = getValue(key).jsonArray.map { it.jsonPrimitive.content }

    private fun JsonObject.flag(key: String) = getValue(key).jsonPrimitive.boolean

    private fun cases(kind: String) = file.objects(kind).also { assertTrue(it.isNotEmpty()) }

    private fun filter(from: JsonObject) =
        EpisodeFilter(
            listened =
                when (val name = from.textOrNull("listened")) {
                    null -> null
                    "inProgress" -> EpisodeFilter.Listened.IN_PROGRESS
                    else -> EpisodeFilter.Listened.valueOf(name.uppercase())
                },
            downloaded = from.flag("downloaded"),
            saved = from.flag("saved"),
            length = from.textOrNull("length")?.let { EpisodeFilter.Length.valueOf(it.uppercase()) },
        )

    @Test
    fun `every shared case of episodes`() {
        for (case in cases("episodes")) {
            val episodes =
                case.objects("episodes").map {
                    SearchableEpisode(
                        EpisodeRef(it.text("podcastId"), it.text("episodeGuid")),
                        SearchText(it.textOrNull("title")),
                        SearchText(it.textOrNull("show")),
                        it.getValue("listedAt").jsonPrimitive.long,
                        EpisodeFacts(
                            positionSec = it.getValue("positionSec").jsonPrimitive.longOrNull,
                            durationSec = it.getValue("durationSec").jsonPrimitive.longOrNull,
                            played = it.getValue("played").jsonPrimitive.booleanOrNull,
                            downloaded = it.flag("downloaded"),
                            saved = it.flag("saved"),
                        ),
                    )
                }
            val terms = SearchTerms.of(case.text("query"))
            val found = EpisodeSearch.find(terms, episodes, filter(case.getValue("filter").jsonObject))
            assertEquals(case.text("name"), case.texts("found"), found.map { it.ref.guid })
        }
    }

    @Test
    fun `every shared case of moments`() {
        for (case in cases("moments")) {
            val terms = SearchTerms.of(case.text("query"))
            val notes =
                case.objects("bookmarks").map {
                    MomentSearch.Note(it.text("id"), it.textOrNull("note"), it.getValue("madeAt").jsonPrimitive.long)
                }
            assertEquals(
                case.text("name"),
                case.texts("foundBookmarks"),
                MomentSearch.notes(terms, notes).map { it.id },
            )
            val transcripts =
                case
                    .objects("transcripts")
                    .sortedWith(
                        compareByDescending<JsonObject> { it.getValue("listedAt").jsonPrimitive.long }
                            .thenBy { it.text("episodeGuid") },
                    ).mapNotNull { transcript ->
                        val paragraphs =
                            transcript
                                .objects(
                                    "paragraphs",
                                ).map { SearchText(it.text("text"), it.textOrNull("speaker")) }
                        MomentSearch.transcript(terms, paragraphs)?.let { transcript.text("episodeGuid") to it }
                    }
            val expected =
                case.objects("foundTranscripts").map {
                    it.text("episodeGuid") to
                        MomentSearch.Hit(
                            it.getValue("paragraph").jsonPrimitive.int,
                            it.getValue("count").jsonPrimitive.int,
                        )
                }
            assertEquals(case.text("name"), expected, transcripts)
        }
    }

    @Test
    fun `every shared case of excerpts`() {
        for (case in cases("excerpts")) {
            val terms = SearchTerms.of(case.text("query"))
            assertEquals(case.text("name"), case.text("excerpt"), MomentSearch.excerpt(terms, case.text("text")))
        }
    }

    @Test
    fun `every shared case of recent searches`() {
        for (case in cases("recent")) {
            assertEquals(
                case.text("name"),
                case.texts("kept"),
                RecentSearches.adding(case.text("searched"), case.texts("recent")),
            )
        }
    }

    @Test
    fun `a missing title is null in the cases, not the word`() {
        assertTrue(cases("episodes").any { case -> case.objects("episodes").any { it["title"] is JsonNull } })
    }
}
