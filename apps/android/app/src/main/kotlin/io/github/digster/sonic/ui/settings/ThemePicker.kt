package io.github.digster.sonic.ui.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.ui.theme.ThemeChoice
import io.github.digster.sonic.ui.theme.colorScheme

private val ThemeChoice.label: Int
    get() =
        when (this) {
            ThemeChoice.WALLPAPER -> R.string.theme_wallpaper
            ThemeChoice.TIDE -> R.string.theme_tide
            ThemeChoice.EMBER -> R.string.theme_ember
            ThemeChoice.INK -> R.string.theme_ink
            ThemeChoice.PLUM -> R.string.theme_plum
            ThemeChoice.MOSS -> R.string.theme_moss
            ThemeChoice.GRAPHITE -> R.string.theme_graphite
        }

/** The themes side by side, each as a sample of its own colours in the mode the phone is in. */
@Composable
internal fun ThemePicker(
    current: ThemeChoice,
    onChoose: (ThemeChoice) -> Unit,
    dark: Boolean = isSystemInDarkTheme(),
) {
    val context = LocalContext.current
    Row(
        Modifier
            .fillMaxWidth()
            .horizontalScroll(rememberScrollState())
            .selectableGroup()
            .padding(horizontal = 8.dp),
    ) {
        ThemeChoice.entries.forEach { choice ->
            val colors =
                colorScheme(choice, dark)
                    ?: if (dark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
            val isCurrent = choice == current
            Column(
                Modifier
                    .clip(MaterialTheme.shapes.medium)
                    .selectable(isCurrent, role = Role.RadioButton) { onChoose(choice) }
                    .padding(8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                val scheme = MaterialTheme.colorScheme
                val ring = if (isCurrent) scheme.primary else scheme.outlineVariant
                Box(
                    Modifier
                        .size(52.dp)
                        .border(if (isCurrent) 3.dp else 1.dp, ring, CircleShape)
                        .padding(5.dp)
                        .clip(CircleShape)
                        .background(colors.surfaceContainerHigh),
                    contentAlignment = Alignment.Center,
                ) {
                    Box(Modifier.size(22.dp).clip(CircleShape).background(colors.primary))
                }
                Text(
                    stringResource(choice.label),
                    style = MaterialTheme.typography.labelMedium,
                    color = if (isCurrent) scheme.primary else scheme.onSurfaceVariant,
                )
            }
        }
    }
}
