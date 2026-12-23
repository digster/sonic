package io.github.digster.sonic.ui.show

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.ShowSettings
import io.github.digster.sonic.core.data.download.AutoDownload
import io.github.digster.sonic.ui.components.SonicIcons
import io.github.digster.sonic.ui.player.SkipChapterDialog
import io.github.digster.sonic.ui.player.speedLabel

/** Keeps the choices made so far when the phone is turned. */
private val ShowSettingsSaver =
    listSaver<ShowSettings, Any?>(
        save = {
            listOf(it.playbackSpeed, it.skipIntroSec, it.skipOutroSec, it.autoDownload, it.notifyNewEpisodes) +
                it.skipChapters
        },
        restore = {
            ShowSettings(
                it[0] as Double?,
                it[1] as Int?,
                it[2] as Int?,
                it[3] as String?,
                it[4] as Boolean?,
                it.drop(5).filterIsInstance<String>(),
            )
        },
    )

/**
 * A show's own settings, which sync with its subscription: its speed, what to
 * skip at both ends of its episodes, whether new ones notify, and which of them
 * download by themselves. "As in Settings" (null) follows this device's
 * defaults. A value written by a newer app that this one does not know shows no
 * choice selected and is kept unless changed.
 */
@Composable
fun ShowSettingsDialog(
    settings: ShowSettings,
    generalSpeed: Double,
    onSave: (ShowSettings) -> Unit,
    onDismiss: () -> Unit,
) {
    var chosen by rememberSaveable(stateSaver = ShowSettingsSaver) { mutableStateOf(settings) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.show_settings)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OwnSpeed(chosen.playbackSpeed, generalSpeed) { chosen = chosen.copy(playbackSpeed = it) }
                Stepper(
                    stringResource(R.string.show_skip_intro),
                    skipLabel(chosen.skipIntroSec),
                    onLess = skipBelow(chosen.skipIntroSec)?.let { { chosen = chosen.copy(skipIntroSec = it) } },
                    onMore = skipAbove(chosen.skipIntroSec)?.let { { chosen = chosen.copy(skipIntroSec = it) } },
                )
                Stepper(
                    stringResource(R.string.show_skip_outro),
                    skipLabel(chosen.skipOutroSec),
                    onLess = skipBelow(chosen.skipOutroSec)?.let { { chosen = chosen.copy(skipOutroSec = it) } },
                    onMore = skipAbove(chosen.skipOutroSec)?.let { { chosen = chosen.copy(skipOutroSec = it) } },
                )
                SkipChapters(chosen.skipChapters, onChange = { chosen = chosen.copy(skipChapters = it) })
                Group(
                    title = stringResource(R.string.show_choices_notify),
                    options =
                        listOf(
                            null to stringResource(R.string.choice_default),
                            true to stringResource(R.string.choice_on),
                            false to stringResource(R.string.choice_off),
                        ),
                    selected = chosen.notifyNewEpisodes,
                    onSelect = { chosen = chosen.copy(notifyNewEpisodes = it) },
                )
                Group(
                    title = stringResource(R.string.show_choices_download),
                    options =
                        listOf(
                            null to stringResource(R.string.choice_default),
                            AutoDownload.OFF.value to stringResource(R.string.auto_download_off),
                            AutoDownload.LATEST.value to stringResource(R.string.auto_download_latest),
                            AutoDownload.ALL.value to stringResource(R.string.auto_download_all),
                        ),
                    selected = chosen.autoDownload,
                    onSelect = { chosen = chosen.copy(autoDownload = it) },
                )
            }
        },
        confirmButton = {
            TextButton(onClick = { onSave(chosen) }) { Text(stringResource(R.string.save)) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
}

/** A switch for a speed of the show's own, which starts at the general one, then its stepper. */
@Composable
private fun OwnSpeed(
    speed: Double?,
    generalSpeed: Double,
    onChange: (Double?) -> Unit,
) {
    val own = speed != null
    Row(
        Modifier
            .fillMaxWidth()
            .toggleable(value = own, role = Role.Switch) { onChange(if (it) generalSpeed else null) },
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(stringResource(R.string.show_own_speed), style = MaterialTheme.typography.bodyLarge)
            Text(
                if (own) {
                    stringResource(R.string.show_own_speed_on)
                } else {
                    stringResource(R.string.show_own_speed_off, speedLabel(generalSpeed.toFloat()))
                },
                style = MaterialTheme.typography.bodySmall,
            )
        }
        Switch(checked = own, onCheckedChange = null)
    }
    if (speed != null) {
        val step = { by: Double -> { onChange(ShowSettings.speedOnTenth(speed + by)) } }
        Stepper(
            stringResource(R.string.show_speed),
            speedLabel(speed.toFloat()),
            onLess = step(-0.1).takeIf { speed > 0.5 },
            onMore = step(0.1).takeIf { speed < 3.0 },
        )
    }
}

/** A setting with a minus and a plus; one that is null has nowhere further to go. */
@Composable
private fun Stepper(
    label: String,
    value: String,
    onLess: (() -> Unit)?,
    onMore: (() -> Unit)?,
) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
        IconButton(onClick = { onLess?.invoke() }, enabled = onLess != null) {
            Icon(SonicIcons.Remove, contentDescription = stringResource(R.string.step_less, label))
        }
        Text(
            value,
            style = MaterialTheme.typography.bodyMedium,
            textAlign = TextAlign.Center,
            maxLines = 1,
            modifier = Modifier.widthIn(min = 56.dp),
        )
        IconButton(onClick = { onMore?.invoke() }, enabled = onMore != null) {
            Icon(Icons.Filled.Add, contentDescription = stringResource(R.string.step_more, label))
        }
    }
}

/** The words by which chapters are skipped, each with a way to take it out, and a way to add more. */
@Composable
internal fun SkipChapters(
    rules: List<String>,
    onChange: (List<String>) -> Unit,
    /** Asks for the words; a test puts its own here, as a dialog with a text field never settles in one. */
    askForWords: @Composable (onSkip: (String) -> Unit, onDismiss: () -> Unit) -> Unit =
        { onSkip, onDismiss -> SkipChapterDialog("", onSkip, onDismiss) },
) {
    var adding by rememberSaveable { mutableStateOf(false) }
    Column {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(stringResource(R.string.show_skip_chapters), style = MaterialTheme.typography.bodyLarge)
                if (rules.isEmpty()) {
                    Text(
                        stringResource(R.string.show_skip_chapters_none),
                        style = MaterialTheme.typography.bodySmall,
                    )
                }
            }
            IconButton(onClick = { adding = true }) {
                Icon(Icons.Filled.Add, contentDescription = stringResource(R.string.show_skip_chapters_add))
            }
        }
        rules.forEach { rule ->
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(rule, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                IconButton(onClick = { onChange(rules - rule) }) {
                    Icon(
                        Icons.Filled.Clear,
                        contentDescription = stringResource(R.string.show_skip_chapters_remove, rule),
                    )
                }
            }
        }
    }
    if (adding) {
        askForWords(
            {
                adding = false
                if (it !in rules) onChange(rules + it)
            },
            { adding = false },
        )
    }
}

/** "None", "45 s", "2 min", "1 min 30 s". */
@Composable
private fun skipLabel(seconds: Int?): String {
    if (seconds == null || seconds <= 0) return stringResource(R.string.show_skip_none)
    val (minutes, rest) = seconds / 60 to seconds % 60
    return listOfNotNull("$minutes min".takeIf { minutes > 0 }, "$rest s".takeIf { rest > 0 }).joinToString(" ")
}

/** The lengths the steppers stop at: every 5 seconds to a minute, 15 to three, 30 to the longest. */
private val skipSteps = (0..60 step 5) + (75..180 step 15) + (210..ShowSettings.LONGEST_SKIP step 30)

/** The next length up from [seconds]; null at the longest. */
internal fun skipAbove(seconds: Int?): Int? = skipSteps.firstOrNull { it > (seconds ?: 0) }

/** The next length down; 0 is none, and null means there is no less. */
internal fun skipBelow(seconds: Int?): Int? = skipSteps.lastOrNull { it < (seconds ?: 0) }

/** A titled set of radio rows; each row as a whole is the touch target. */
@Composable
private fun <T> Group(
    title: String,
    options: List<Pair<T, String>>,
    selected: T,
    onSelect: (T) -> Unit,
) {
    Column(Modifier.selectableGroup()) {
        Text(title, style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(vertical = 4.dp))
        options.forEach { (value, label) ->
            Row(
                Modifier
                    .fillMaxWidth()
                    .selectable(selected = value == selected, role = Role.RadioButton, onClick = { onSelect(value) })
                    .padding(vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                RadioButton(selected = value == selected, onClick = null)
                Text(label, style = MaterialTheme.typography.bodyLarge)
            }
        }
    }
}
