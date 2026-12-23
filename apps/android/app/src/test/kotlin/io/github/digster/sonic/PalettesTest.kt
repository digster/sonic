package io.github.digster.sonic

import androidx.compose.material3.ColorScheme
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toArgb
import io.github.digster.sonic.ui.theme.Palette
import io.github.digster.sonic.ui.theme.ThemeChoice
import io.github.digster.sonic.ui.theme.colorScheme
import io.github.digster.sonic.ui.theme.onBlack
import io.github.digster.sonic.ui.theme.palette
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The palettes are the plan's (fixtures/themes), and text can be read on every surface of every theme. */
class PalettesTest {
    private val chosen = ThemeChoice.entries - ThemeChoice.WALLPAPER

    private fun Palette.colors() =
        mapOf(
            "background" to background,
            "surface" to surface,
            "raised" to raised,
            "ink" to ink,
            "secondaryInk" to secondaryInk,
            "line" to line,
            "accent" to accent,
            "onAccent" to onAccent,
            "softAccent" to softAccent,
            "onSoftAccent" to onSoftAccent,
            "tint" to tint,
            "onTint" to onTint,
        ).mapValues { "#%06X".format(it.value.toArgb() and 0xFFFFFF) }

    @Test
    fun `the palettes are the plan's`() {
        // The tests run in apps/android/app.
        val file = File("../../../fixtures/themes/palettes.json")
        val palettes =
            Json
                .parseToJsonElement(file.readText())
                .jsonObject
                .getValue("palettes")
                .jsonArray
        assertEquals(chosen.map { it.name.lowercase() }, palettes.map { it.text("name") })
        for ((theme, expected) in chosen.zip(palettes)) {
            for ((mode, dark) in listOf("light" to false, "dark" to true)) {
                val colors =
                    expected.jsonObject
                        .getValue(mode)
                        .jsonObject
                        .mapValues { it.value.jsonPrimitive.content }
                assertEquals("$theme $mode", colors, theme.palette(dark)!!.colors())
            }
        }
    }

    private fun JsonElement.text(key: String) = jsonObject.getValue(key).jsonPrimitive.content

    private fun contrast(
        a: Color,
        b: Color,
    ): Float {
        val (light, dark) = listOf(a.luminance(), b.luminance()).sortedDescending()
        return (light + 0.05f) / (dark + 0.05f)
    }

    /** Every pair the screens write text with. */
    private fun ColorScheme.pairs() =
        mapOf(
            "text" to (onSurface to surface),
            "text on a card" to (onSurface to surfaceContainer),
            "text on a raised tile" to (onSurface to surfaceContainerHigh),
            "text on the highest" to (onSurface to surfaceContainerHighest),
            "quiet text" to (onSurfaceVariant to surface),
            "quiet text on a card" to (onSurfaceVariant to surfaceContainer),
            "a link" to (primary to surface),
            "a link on a card" to (primary to surfaceContainer),
            "a dialog's button" to (primary to surfaceContainerHigh),
            "a button" to (onPrimary to primary),
            "a soft fill" to (onPrimaryContainer to primaryContainer),
            "a chosen chip" to (onSecondaryContainer to secondaryContainer),
            "a secondary fill" to (onSecondary to secondary),
            "the second colour" to (onTertiary to tertiary),
            "its soft fill" to (onTertiaryContainer to tertiaryContainer),
        )

    @Test
    fun `text can be read on every surface of every theme, on black too`() {
        val poor = mutableListOf<String>()
        for (theme in chosen) {
            val dark = colorScheme(theme, dark = true)!!
            val schemes =
                mapOf("light" to colorScheme(theme, dark = false)!!, "dark" to dark, "black" to dark.onBlack())
            for ((mode, scheme) in schemes) {
                for ((what, pair) in scheme.pairs()) {
                    val ratio = contrast(pair.first, pair.second)
                    if (ratio < 4.5f) poor += "%s %s, %s: %.2f".format(theme, mode, what, ratio)
                }
            }
        }
        assertTrue(poor.joinToString("\n"), poor.isEmpty())
    }

    @Test
    fun `on black the page is black, and what lies on it can still be told from it`() {
        for (theme in chosen) {
            val black = colorScheme(theme, dark = true)!!.onBlack()
            assertEquals(Color.Black, black.background)
            assertEquals(Color.Black, black.surface)
            assertTrue("$theme", black.surfaceContainer != Color.Black && black.surfaceContainerLow != Color.Black)
        }
    }
}
