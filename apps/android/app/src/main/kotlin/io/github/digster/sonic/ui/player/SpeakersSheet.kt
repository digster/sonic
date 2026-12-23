package io.github.digster.sonic.ui.player

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.playback.SoundOutput
import io.github.digster.sonic.core.playback.SpeakerDevice
import io.github.digster.sonic.ui.components.SonicIcons

/** Where to play: this phone, or a speaker in reach. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SpeakersSheet(
    output: SoundOutput,
    devices: List<SpeakerDevice>,
    onPhone: () -> Unit,
    onDevice: (SpeakerDevice) -> Unit,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded)),
    ) {
        SpeakersList(output, devices, onPhone, onDevice)
    }
}

@Composable
fun SpeakersList(
    output: SoundOutput,
    devices: List<SpeakerDevice>,
    onPhone: () -> Unit,
    onDevice: (SpeakerDevice) -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
        Text(
            stringResource(R.string.cast_title),
            style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
        )
        (output as? SoundOutput.Phone)?.failed?.let { name ->
            Text(
                stringResource(R.string.cast_failed, name),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.error,
                modifier =
                    Modifier
                        .padding(horizontal = 16.dp, vertical = 8.dp)
                        .semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
        // The connection knows its speaker by name; two of one name are told apart by trying.
        val chosen =
            when (output) {
                is SoundOutput.Phone -> null
                is SoundOutput.Connecting -> output.name
                is SoundOutput.On -> output.speaker.name
            }
        Column(Modifier.selectableGroup()) {
            Place(
                SonicIcons.Phone,
                stringResource(R.string.cast_phone),
                isChosen = output is SoundOutput.Phone,
                onClick = onPhone,
            )
            devices.forEach { device ->
                Place(
                    when (device.kind) {
                        SpeakerDevice.Kind.SPEAKER -> SonicIcons.Speaker
                        SpeakerDevice.Kind.GROUP -> SonicIcons.SpeakerGroup
                        SpeakerDevice.Kind.TV -> SonicIcons.Tv
                    },
                    device.name,
                    isChosen = output is SoundOutput.On && device.name == chosen,
                    isConnecting = output is SoundOutput.Connecting && device.name == chosen,
                    note = if (device.kind == SpeakerDevice.Kind.GROUP) stringResource(R.string.cast_group) else null,
                    onClick = { onDevice(device) },
                )
            }
        }
        if (devices.isEmpty()) {
            ListItem(
                supportingContent = { Text(stringResource(R.string.cast_looking_body)) },
                leadingContent = { CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp) },
                colors = ListItemDefaults.colors(containerColor = Color.Transparent),
            ) { Text(stringResource(R.string.cast_looking)) }
        }
    }
}

@Composable
private fun Place(
    icon: ImageVector,
    name: String,
    isChosen: Boolean,
    onClick: () -> Unit,
    isConnecting: Boolean = false,
    note: String? = null,
) {
    val colors = MaterialTheme.colorScheme
    ListItem(
        supportingContent =
            when {
                isConnecting -> ({ Text(stringResource(R.string.cast_connecting, name)) })
                note != null -> ({ Text(note) })
                else -> null
            },
        leadingContent = { Icon(icon, contentDescription = null) },
        trailingContent =
            when {
                isConnecting -> ({ CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp) })
                isChosen -> ({ Icon(Icons.Filled.Check, contentDescription = null) })
                else -> null
            },
        colors =
            ListItemDefaults.colors(
                containerColor = Color.Transparent,
                headlineColor = if (isChosen) colors.primary else colors.onSurface,
                leadingIconColor = if (isChosen) colors.primary else colors.onSurfaceVariant,
                trailingIconColor = colors.primary,
            ),
        modifier = Modifier.selectable(selected = isChosen, role = Role.RadioButton, onClick = onClick),
    ) { Text(name, maxLines = 1, overflow = TextOverflow.Ellipsis) }
}
