package io.github.digster.sonic.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.platform.LocalContext

/*
 * "Tide", the first design in the plan's Screens and design chapter (docs/plan.html,
 * classes th-tide-l and th-tide-d). The app's own surfaces stay neutral; colour comes
 * from the system's Material You palette and, later, from episode artwork. Tide is the
 * fallback when dynamic colour is off, and the first of the palettes to choose from.
 */
internal val TideLight: ColorScheme =
    lightColorScheme(
        primary = Color(0xFF0A6A5C),
        onPrimary = Color(0xFFFFFFFF),
        primaryContainer = Color(0xFFBFE9DF),
        onPrimaryContainer = Color(0xFF04261F),
        background = Color(0xFFF4F8F6),
        onBackground = Color(0xFF121B18),
        surface = Color(0xFFF4F8F6),
        onSurface = Color(0xFF121B18),
        surfaceVariant = Color(0xFFE6EEEA),
        onSurfaceVariant = Color(0xFF51605B),
        surfaceContainer = Color(0xFFE6EEEA),
        surfaceContainerHigh = Color(0xFFD5E1DC),
        outlineVariant = Color(0xFFC5D0CB),
        tertiary = Color(0xFFB4472A),
        onTertiary = Color(0xFFFFFFFF),
        // Secondary and the remaining surface tones, so no Material default (purple) shows
        // through in sliders, chips and tracks: muted teals derived from the Tide accent.
        secondary = Color(0xFF4A635D),
        onSecondary = Color(0xFFFFFFFF),
        secondaryContainer = Color(0xFFCCE8E0),
        onSecondaryContainer = Color(0xFF06201B),
        surfaceContainerLowest = Color(0xFFFFFFFF),
        surfaceContainerLow = Color(0xFFEDF3F0),
        surfaceContainerHighest = Color(0xFFCCD9D3),
    )

internal val TideDark: ColorScheme =
    darkColorScheme(
        primary = Color(0xFF63D3BC),
        onPrimary = Color(0xFF00382F),
        primaryContainer = Color(0xFF0B4D43),
        onPrimaryContainer = Color(0xFFBFE9DF),
        background = Color(0xFF0D1412),
        onBackground = Color(0xFFE2E9E6),
        surface = Color(0xFF0D1412),
        onSurface = Color(0xFFE2E9E6),
        surfaceVariant = Color(0xFF18211E),
        onSurfaceVariant = Color(0xFF9FADA8),
        surfaceContainer = Color(0xFF18211E),
        surfaceContainerHigh = Color(0xFF26332E),
        outlineVariant = Color(0xFF34413C),
        tertiary = Color(0xFFF2987A),
        onTertiary = Color(0xFF3D1206),
        secondary = Color(0xFFB1CCC4),
        onSecondary = Color(0xFF1C352F),
        secondaryContainer = Color(0xFF334B45),
        onSecondaryContainer = Color(0xFFCCE8E0),
        surfaceContainerLowest = Color(0xFF080E0C),
        surfaceContainerLow = Color(0xFF141C19),
        surfaceContainerHighest = Color(0xFF303D38),
    )

/** What the colours come from. The names are kept in Settings: do not change them. */
enum class ThemeChoice {
    /** The wallpaper, as Android's own apps do (Material You). */
    WALLPAPER,
    TIDE,
    EMBER,
    INK,
    PLUM,
    MOSS,
    GRAPHITE,
}

/** How Sonic looks on this phone. */
data class Look(
    val theme: ThemeChoice = ThemeChoice.WALLPAPER,
    /** In dark mode the page is black: the phone's screen turns those pixels off. */
    val trueBlack: Boolean = false,
    /** Lists of episodes with lower rows. */
    val compactLists: Boolean = false,
)

/** Whether lists of episodes have lower rows. */
val LocalCompactLists = staticCompositionLocalOf { false }

/** The palette of a theme; null for the wallpaper's, which Android has. */
internal fun ThemeChoice.palette(dark: Boolean): Palette? =
    when (this) {
        ThemeChoice.WALLPAPER -> null
        ThemeChoice.TIDE -> if (dark) Palettes.tideDark else Palettes.tideLight
        ThemeChoice.EMBER -> if (dark) Palettes.emberDark else Palettes.emberLight
        ThemeChoice.INK -> if (dark) Palettes.inkDark else Palettes.inkLight
        ThemeChoice.PLUM -> if (dark) Palettes.plumDark else Palettes.plumLight
        ThemeChoice.MOSS -> if (dark) Palettes.mossDark else Palettes.mossLight
        ThemeChoice.GRAPHITE -> if (dark) Palettes.graphiteDark else Palettes.graphiteLight
    }

/**
 * The colours of [theme], or null for the wallpaper's. Tide's are its own, as
 * designed. The others' palettes leave some of Material's roles open, which would
 * show its purple: those are mixed from their neighbours.
 */
internal fun colorScheme(
    theme: ThemeChoice,
    dark: Boolean,
): ColorScheme? {
    if (theme == ThemeChoice.TIDE) return if (dark) TideDark else TideLight
    val palette = theme.palette(dark) ?: return null
    return with(palette) {
        (if (dark) darkColorScheme() else lightColorScheme()).copy(
            primary = accent,
            onPrimary = onAccent,
            primaryContainer = softAccent,
            onPrimaryContainer = onSoftAccent,
            background = background,
            onBackground = ink,
            surface = background,
            onSurface = ink,
            surfaceVariant = surface,
            onSurfaceVariant = secondaryInk,
            surfaceTint = accent,
            surfaceContainerLowest = lerp(background, if (dark) Color.Black else Color.White, 0.6f),
            surfaceContainerLow = lerp(background, surface, 0.5f),
            surfaceContainer = surface,
            surfaceContainerHigh = raised,
            surfaceContainerHighest = lerp(raised, line, 0.5f),
            outline = lerp(line, secondaryInk, 0.6f),
            outlineVariant = line,
            secondary = lerp(secondaryInk, accent, 0.3f),
            onSecondary = onAccent,
            secondaryContainer = lerp(raised, softAccent, 0.6f),
            onSecondaryContainer = onSoftAccent,
            tertiary = tint,
            onTertiary = onTint,
            tertiaryContainer = lerp(raised, tint, 0.25f),
            onTertiaryContainer = ink,
        )
    }
}

/** The dark colours with a black page. What lies on it keeps its own, or it could not be told from it. */
internal fun ColorScheme.onBlack(): ColorScheme =
    copy(
        background = Color.Black,
        surface = Color.Black,
        surfaceDim = Color.Black,
        surfaceContainerLowest = Color.Black,
        surfaceContainerLow = lerp(Color.Black, surfaceContainer, 0.5f),
    )

/** Sonic's Material 3 theme, as [look] has it. */
@Composable
fun SonicTheme(
    look: Look,
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    val context = LocalContext.current
    val colors =
        remember(look.theme, look.trueBlack, darkTheme, context) {
            val colors =
                colorScheme(look.theme, darkTheme)
                    ?: if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
            if (darkTheme && look.trueBlack) colors.onBlack() else colors
        }
    CompositionLocalProvider(LocalCompactLists provides look.compactLists) {
        MaterialTheme(colorScheme = colors, content = content)
    }
}

/** The theme for previews and tests: Tide, or with [dynamicColor] the wallpaper's colours. */
@Composable
fun SonicTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    dynamicColor: Boolean = true,
    content: @Composable () -> Unit,
) = SonicTheme(Look(if (dynamicColor) ThemeChoice.WALLPAPER else ThemeChoice.TIDE), darkTheme, content)
