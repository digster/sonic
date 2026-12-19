package io.github.digster.sonic.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext

/*
 * "Tide", the first design in the plan's Screens and design chapter (docs/plan.html,
 * classes th-tide-l and th-tide-d). The app's own surfaces stay neutral; colour comes
 * from the system's Material You palette and, later, from episode artwork. Tide is the
 * fallback when dynamic colour is off, and the base for the theme picker (decision D13).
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

/**
 * Sonic's Material 3 theme. [dynamicColor] follows the wallpaper (Material You),
 * available on every supported Android version (minSdk 36).
 */
@Composable
fun SonicTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    dynamicColor: Boolean = true,
    content: @Composable () -> Unit,
) {
    val context = LocalContext.current
    val colorScheme =
        when {
            dynamicColor && darkTheme -> dynamicDarkColorScheme(context)
            dynamicColor -> dynamicLightColorScheme(context)
            darkTheme -> TideDark
            else -> TideLight
        }
    MaterialTheme(colorScheme = colorScheme, content = content)
}
