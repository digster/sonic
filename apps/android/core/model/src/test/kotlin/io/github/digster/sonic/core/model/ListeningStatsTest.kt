package io.github.digster.sonic.core.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.ZoneId

/** Every case in fixtures/listening-stats; the Mac runs the same ones. */
class ListeningStatsTest {
    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.content

    private fun JsonObject.number(key: String) = getValue(key).jsonPrimitive.long

    private fun JsonObject.objects(key: String) = getValue(key).jsonArray.map { it.jsonObject }

    @Test
    fun `every shared case`() {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val file = Json.parseToJsonElement(File(root, "fixtures/listening-stats/cases.json").readText()).jsonObject
        val cases = file.objects("cases")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val stats =
                ListeningStats.of(
                    case.objects("stretches").map {
                        ListeningStretch(
                            EpisodeRef(it.text("podcastId"), it.text("episodeGuid")),
                            it.number("startedAt"),
                            it.number("listenedSec"),
                            it.getValue("completed").jsonPrimitive.boolean,
                        )
                    },
                    StatsPeriod.valueOf(case.text("period").uppercase()),
                    LocalDate.parse(case.text("on")),
                    ZoneId.of(case.text("timeZone")),
                    DayOfWeek.of(case.getValue("firstWeekday").jsonPrimitive.int),
                )
            val expected =
                ListeningStats(
                    case.objects("bars").map {
                        ListeningStats.Bar(LocalDate.parse(it.text("start")), it.number("listenedSec"))
                    },
                    case.objects("shows").map {
                        ListeningStats.ShowTime(it.text("podcastId"), it.number("listenedSec"))
                    },
                    case.getValue("episodes").jsonPrimitive.int,
                    case.getValue("finished").jsonPrimitive.int,
                    case.getValue("hasEarlier").jsonPrimitive.boolean,
                )
            assertEquals(case.text("name"), expected, stats)
            assertEquals(case.text("name"), case.number("listenedSec"), stats.listenedSec)
        }
    }
}
