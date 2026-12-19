package io.github.digster.sonic.ui.show

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.download.AutoDownload

/**
 * A show's own choices, which sync with its subscription: whether its new
 * episodes notify, and which of them download by themselves. "As in Settings"
 * (null) follows this device's defaults. A value written by a newer app that
 * this one does not know shows no choice selected and is kept unless changed.
 */
@Composable
fun ShowChoicesDialog(
    notify: Boolean?,
    autoDownload: String?,
    onSave: (notify: Boolean?, autoDownload: String?) -> Unit,
    onDismiss: () -> Unit,
) {
    var notifyChoice by rememberSaveable { mutableStateOf(notify) }
    var downloadChoice by rememberSaveable { mutableStateOf(autoDownload) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.show_choices)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Group(
                    title = stringResource(R.string.show_choices_notify),
                    options =
                        listOf(
                            null to stringResource(R.string.choice_default),
                            true to stringResource(R.string.choice_on),
                            false to stringResource(R.string.choice_off),
                        ),
                    selected = notifyChoice,
                    onSelect = { notifyChoice = it },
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
                    selected = downloadChoice,
                    onSelect = { downloadChoice = it },
                )
            }
        },
        confirmButton = {
            TextButton(onClick = { onSave(notifyChoice, downloadChoice) }) { Text(stringResource(R.string.save)) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
}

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
