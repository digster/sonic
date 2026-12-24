package io.github.digster.sonic.ui.settings

import android.text.format.DateUtils
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.download.AutoDownload
import io.github.digster.sonic.core.playback.SoundSettings
import io.github.digster.sonic.settings.Settings
import io.github.digster.sonic.ui.theme.Look

/** What the settings screen can change. */
interface SettingsActions {
    fun setRefreshInterval(minutes: Int)

    /** Checks every show now. */
    fun refreshNow()

    /** On: Android's dialog to let Sonic run in the background. Off: the system list, where it is taken back. */
    fun setKeepAwake(on: Boolean)

    /** Opens Samsung's "Never sleeping apps" list. */
    fun openSamsungSleepingApps()

    fun setSkipBack(seconds: Int)

    fun setSkipForward(seconds: Int)

    /** Trim silence and voice boost. */
    fun setSound(sound: SoundSettings)

    /** Skipping the ads that the Mac found. */
    fun setSkipAds(value: Boolean)

    /** The theme, true black and compact lists. */
    fun setLook(look: Look)

    fun setNotifyNewEpisodes(value: Boolean)

    /** Asks the system for permission to notify, or opens its settings page when it will not ask. */
    fun allowNotifications()

    fun setWifiOnly(value: Boolean)

    fun setAutoDownload(value: AutoDownload)

    fun setRemoveAfterPlaying(value: Boolean)
}

/** What Settings shows besides the settings themselves: the last check, and what Android allows. */
data class SettingsStatus(
    val lastRefreshAt: Long? = null,
    val refreshing: Boolean = false,
    /** Whether Android lets Sonic notify at all. */
    val notificationsAllowed: Boolean = true,
    /** Whether Android exempts Sonic from battery optimisation. */
    val backgroundUnrestricted: Boolean = true,
    /** Whether the phone has Samsung's sleeping-apps lists. */
    val samsungSleepingApps: Boolean = false,
)

/**
 * This device's settings: how it looks for new episodes and tells about them,
 * how it stays awake for that, and how downloads behave. [settings] is null
 * while loading.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SettingsScreen(
    settings: Settings?,
    status: SettingsStatus,
    version: String,
    actions: SettingsActions,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
    nowMillis: () -> Long = System::currentTimeMillis,
    /** The Google Drive section (ui/sync), first as in the plan's mockup; empty in previews and tests. */
    driveSection: (@Composable () -> Unit)? = null,
) {
    var choosingInterval by rememberSaveable { mutableStateOf(false) }
    var choosingSkipBack by rememberSaveable { mutableStateOf(false) }
    var choosingSkipForward by rememberSaveable { mutableStateOf(false) }
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.settings)) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
            )
        },
    ) { padding ->
        if (settings == null) return@Scaffold
        Column(Modifier.padding(padding).fillMaxSize().verticalScroll(rememberScrollState())) {
            if (driveSection != null) {
                SectionTitle(stringResource(R.string.settings_drive))
                driveSection()
                HorizontalDivider(Modifier.padding(vertical = 8.dp))
            }
            SectionTitle(stringResource(R.string.settings_look))
            ThemePicker(settings.look.theme, onChoose = { actions.setLook(settings.look.copy(theme = it)) })
            SwitchRow(
                title = stringResource(R.string.true_black),
                body = stringResource(R.string.true_black_body),
                checked = settings.look.trueBlack,
                onChange = { actions.setLook(settings.look.copy(trueBlack = it)) },
            )
            SwitchRow(
                title = stringResource(R.string.compact_lists),
                body = stringResource(R.string.compact_lists_body),
                checked = settings.look.compactLists,
                onChange = { actions.setLook(settings.look.copy(compactLists = it)) },
            )
            HorizontalDivider(Modifier.padding(vertical = 8.dp))
            SectionTitle(stringResource(R.string.settings_new_episodes))
            Column(
                Modifier
                    .fillMaxWidth()
                    .clickable { choosingInterval = true }
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(stringResource(R.string.refresh_interval), style = MaterialTheme.typography.bodyLarge)
                Text(
                    intervalLabel(settings.refreshIntervalMinutes),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            // When the last check ran, and a way to check now (the plan's mitigation for
            // background checks that the system delays).
            Row(
                Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    status.lastRefreshAt?.let {
                        stringResource(
                            R.string.last_checked,
                            DateUtils.getRelativeTimeSpanString(it, nowMillis(), DateUtils.MINUTE_IN_MILLIS).toString(),
                        )
                    } ?: stringResource(R.string.never_checked),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.weight(1f),
                )
                if (status.refreshing) {
                    CircularProgressIndicator(Modifier.padding(horizontal = 16.dp).size(20.dp), strokeWidth = 2.dp)
                } else {
                    TextButton(onClick = actions::refreshNow) { Text(stringResource(R.string.check_now)) }
                }
            }
            // On only when both the setting and Android allow it; while Android does not,
            // the row explains and turning it on asks for permission.
            SwitchRow(
                title = stringResource(R.string.notify_new),
                body =
                    stringResource(
                        if (settings.notifyNewEpisodes && !status.notificationsAllowed) {
                            R.string.notify_blocked
                        } else {
                            R.string.notify_new_body
                        },
                    ),
                checked = settings.notifyNewEpisodes && status.notificationsAllowed,
                onChange = { on ->
                    if (on &&
                        !status.notificationsAllowed
                    ) {
                        actions.allowNotifications()
                    } else {
                        actions.setNotifyNewEpisodes(on)
                    }
                },
            )
            // The plan's "Keep Sonic awake": Android's battery exemption, which Sonic can read back.
            SwitchRow(
                title = stringResource(R.string.keep_awake),
                body = stringResource(R.string.keep_awake_body),
                checked = status.backgroundUnrestricted,
                onChange = actions::setKeepAwake,
            )
            // Samsung's own sleeping apps sit on top of Android's; Sonic can only open the list.
            if (status.samsungSleepingApps) {
                Column(
                    Modifier
                        .fillMaxWidth()
                        .clickable(onClick = actions::openSamsungSleepingApps)
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(stringResource(R.string.samsung_sleeping), style = MaterialTheme.typography.bodyLarge)
                    Text(
                        stringResource(R.string.samsung_sleeping_body),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
            HorizontalDivider(Modifier.padding(vertical = 8.dp))
            SectionTitle(stringResource(R.string.settings_playback))
            ChoiceRow(stringResource(R.string.skip_back_setting), secondsLabel(settings.skipBackSec)) {
                choosingSkipBack = true
            }
            ChoiceRow(stringResource(R.string.skip_forward_setting), secondsLabel(settings.skipForwardSec)) {
                choosingSkipForward = true
            }
            SwitchRow(
                title = stringResource(R.string.trim_silence),
                body = stringResource(R.string.trim_silence_body),
                checked = settings.sound.trimSilence,
                onChange = { actions.setSound(settings.sound.copy(trimSilence = it)) },
            )
            SwitchRow(
                title = stringResource(R.string.voice_boost),
                body = stringResource(R.string.voice_boost_body),
                checked = settings.sound.voiceBoost,
                onChange = { actions.setSound(settings.sound.copy(voiceBoost = it)) },
            )
            SwitchRow(
                title = stringResource(R.string.skip_ads),
                body = stringResource(R.string.skip_ads_body),
                checked = settings.skipAds,
                onChange = actions::setSkipAds,
            )
            HorizontalDivider(Modifier.padding(vertical = 8.dp))
            SectionTitle(stringResource(R.string.settings_downloads))
            SwitchRow(
                title = stringResource(R.string.wifi_only),
                body = stringResource(R.string.wifi_only_body),
                checked = settings.wifiOnly,
                onChange = actions::setWifiOnly,
            )
            Column(
                Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(stringResource(R.string.auto_download), style = MaterialTheme.typography.bodyLarge)
                Text(
                    stringResource(R.string.auto_download_body),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
                val choices =
                    listOf(
                        AutoDownload.OFF to R.string.auto_download_off,
                        AutoDownload.LATEST to R.string.auto_download_latest,
                        AutoDownload.ALL to R.string.auto_download_all,
                    )
                SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(top = 8.dp)) {
                    choices.forEachIndexed { index, (value, label) ->
                        SegmentedButton(
                            selected = settings.autoDownload == value,
                            onClick = { actions.setAutoDownload(value) },
                            shape = SegmentedButtonDefaults.itemShape(index, choices.size),
                        ) { Text(stringResource(label)) }
                    }
                }
            }
            SwitchRow(
                title = stringResource(R.string.remove_after_playing),
                body = stringResource(R.string.remove_after_playing_body),
                checked = settings.removeAfterPlaying,
                onChange = actions::setRemoveAfterPlaying,
            )
            HorizontalDivider(Modifier.padding(vertical = 8.dp))
            SectionTitle(stringResource(R.string.settings_about))
            Text(
                stringResource(R.string.version, version),
                style = MaterialTheme.typography.bodyLarge,
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
            )
        }
    }

    if (choosingInterval && settings != null) {
        ChoiceDialog(
            title = stringResource(R.string.refresh_interval),
            options = Settings.REFRESH_INTERVALS,
            current = settings.refreshIntervalMinutes,
            label = { intervalLabel(it) },
            onChoose = {
                choosingInterval = false
                actions.setRefreshInterval(it)
            },
            onDismiss = { choosingInterval = false },
        )
    }
    if (choosingSkipBack && settings != null) {
        ChoiceDialog(
            title = stringResource(R.string.skip_back_setting),
            options = Settings.SKIP_BACK_OPTIONS,
            current = settings.skipBackSec,
            label = { secondsLabel(it) },
            onChoose = {
                choosingSkipBack = false
                actions.setSkipBack(it)
            },
            onDismiss = { choosingSkipBack = false },
        )
    }
    if (choosingSkipForward && settings != null) {
        ChoiceDialog(
            title = stringResource(R.string.skip_forward_setting),
            options = Settings.SKIP_FORWARD_OPTIONS,
            current = settings.skipForwardSec,
            label = { secondsLabel(it) },
            onChoose = {
                choosingSkipForward = false
                actions.setSkipForward(it)
            },
            onDismiss = { choosingSkipForward = false },
        )
    }
}

/** "Every 15 minutes", "Every 5 hours", "Once a day", or "Only when I refresh or open Sonic" for 0. */
@Composable
private fun intervalLabel(minutes: Int): String =
    when {
        minutes == 0 -> stringResource(R.string.interval_off)
        minutes == MINUTES_PER_DAY -> stringResource(R.string.interval_daily)
        minutes % 60 == 0 -> pluralStringResource(R.plurals.every_hours, minutes / 60, minutes / 60)
        else -> pluralStringResource(R.plurals.every_minutes, minutes, minutes)
    }

private const val MINUTES_PER_DAY = 24 * 60

/** "15 seconds". */
@Composable
private fun secondsLabel(seconds: Int): String = pluralStringResource(R.plurals.seconds, seconds, seconds)

/** A setting with a few values: its name, its value, and a dialog to change it. */
@Composable
private fun ChoiceRow(
    title: String,
    value: String,
    onClick: () -> Unit,
) {
    Column(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Text(title, style = MaterialTheme.typography.bodyLarge)
        Text(value, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** The values a setting offers, one tap to choose. */
@Composable
private fun ChoiceDialog(
    title: String,
    options: List<Int>,
    current: Int,
    label: @Composable (Int) -> String,
    onChoose: (Int) -> Unit,
    onDismiss: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(Modifier.selectableGroup().verticalScroll(rememberScrollState())) {
                options.forEach { option ->
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .selectable(
                                selected = option == current,
                                role = Role.RadioButton,
                                onClick = { onChoose(option) },
                            ).padding(vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        RadioButton(selected = option == current, onClick = null)
                        Text(label(option), style = MaterialTheme.typography.bodyLarge)
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
}

@Composable
private fun SectionTitle(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.titleSmall,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 4.dp),
    )
}

/** A setting that is on or off: the whole row toggles it, as Material lists do. */
@Composable
private fun SwitchRow(
    title: String,
    body: String,
    checked: Boolean,
    onChange: (Boolean) -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .toggleable(value = checked, role = Role.Switch, onValueChange = onChange)
            .padding(horizontal = 16.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = MaterialTheme.typography.bodyLarge)
            Text(body, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        // The row handles the toggle; the switch only shows it.
        Switch(checked = checked, onCheckedChange = null)
    }
}
