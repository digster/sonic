package io.github.digster.sonic.core.model

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.time.LocalDate
import java.time.ZoneId

/** Every case in fixtures/listening-days; the Mac runs the same ones. */
class ListeningDaysTest {
    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.content

    private fun JsonObject.number(key: String) = getValue(key).jsonPrimitive.long

    private fun JsonObject.objects(key: String) = getValue(key).jsonArray.map { it.jsonObject }

    private fun JsonObject.ref() = EpisodeRef(text("podcastId"), text("episodeGuid"))

    @Test
    fun `every shared case`() {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val cases =
            Json
                .parseToJsonElement(File(root, "fixtures/listening-days/cases.json").readText())
                .jsonObject
                .objects("cases")
        assertTrue(cases.isNotEmpty())
        for (case in cases) {
            val stretches =
                case.objects("stretches").map {
                    ListeningStretch(
                        it.ref(),
                        it.number("startedAt"),
                        it.number("listenedSec"),
                        it.getValue("completed").jsonPrimitive.booleanOrNull == true,
                    )
                }
            val days =
                ListeningDays.of(
                    stretches,
                    ZoneId.of(case.text("timeZone")),
                    case.getValue("more").jsonPrimitive.boolean,
                )
            val expected =
                case.objects("days").map { day ->
                    ListeningDay(
                        LocalDate.parse(day.text("date")),
                        day.objects("episodes").map {
                            HeardEpisode(
                                it.ref(),
                                it.number("lastStartedAt"),
                                it.number("listenedSec"),
                                it.getValue("finished").jsonPrimitive.boolean,
                            )
                        },
                    )
                }
            assertEquals(case.text("name"), expected, days)
            assertEquals(
                case.text("name"),
                case.objects("days").map { it.number("listenedSec") },
                days.map { it.listenedSec },
            )
        }
    }
}
