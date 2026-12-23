package io.github.digster.sonic.ui.onboarding

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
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
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.PlaylistImportResult
import io.github.digster.sonic.sync.SyncStatus

/** What Android and Samsung allow, for the second step's rows. */
data class SetupStatus(
    val notificationsAllowed: Boolean = false,
    val backgroundUnrestricted: Boolean = false,
    /** Whether the phone has Samsung's sleeping-apps lists (the row shows only then). */
    val samsungSleepingApps: Boolean = false,
    /** Whether the list was opened from Sonic: the closest Sonic can get to knowing it was done. */
    val samsungStepDone: Boolean = false,
)

/** What the first run can ask for. */
interface OnboardingActions {
    fun importSubscriptions()

    fun importSavedEpisodes()

    fun follow(address: String)

    /** Connects Google Drive, to take the library from another device. */
    fun connectDrive() {}

    fun next()

    fun back()

    fun allowNotifications()

    fun allowBackground()

    fun openSamsungSleepingApps()

    /** Leaves the first run for good; the app opens on Home from then on. */
    fun finish()
}

/**
 * The first run, in two steps: bring the shows in (a subscription list, the
 * Spotify import's saved episodes, or a show by its address), then let Sonic
 * find new episodes on time (notifications, background activity, and on a
 * Samsung phone its "Never sleeping apps" list). Everything here can be done
 * later from Library and Settings, so every step can be skipped.
 */
@Composable
fun OnboardingScreen(
    state: OnboardingState,
    setup: SetupStatus,
    actions: OnboardingActions,
    modifier: Modifier = Modifier,
    drive: SyncStatus = SyncStatus(),
) {
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        bottomBar = {
            Row(
                Modifier.fillMaxWidth().windowInsetsPadding(WindowInsets.safeDrawing).padding(16.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
            ) {
                when (state.step) {
                    OnboardingStep.SHOWS -> {
                        Button(onClick = actions::next) { Text(stringResource(R.string.onboarding_continue)) }
                    }

                    OnboardingStep.STAY_UP_TO_DATE -> {
                        TextButton(onClick = actions::back) { Text(stringResource(R.string.back)) }
                        Button(onClick = actions::finish) { Text(stringResource(R.string.onboarding_finish)) }
                    }
                }
            }
        },
    ) { padding ->
        Column(
            Modifier
                .padding(padding)
                // The buttons below already stand clear of the keyboard: not a second time.
                .consumeWindowInsets(padding)
                .fillMaxSize()
                .windowInsetsPadding(WindowInsets.safeDrawing)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 24.dp, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Text(
                stringResource(R.string.onboarding_step, state.step.ordinal + 1, OnboardingStep.entries.size),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.primary,
            )
            when (state.step) {
                OnboardingStep.SHOWS -> ShowsStep(state, drive, actions)
                OnboardingStep.STAY_UP_TO_DATE -> UpToDateStep(setup, actions)
            }
        }
    }
}

@Composable
private fun ShowsStep(
    state: OnboardingState,
    drive: SyncStatus,
    actions: OnboardingActions,
) {
    Heading(stringResource(R.string.onboarding_welcome), stringResource(R.string.onboarding_welcome_body))
    OptionCard(
        stringResource(R.string.onboarding_subscriptions),
        stringResource(R.string.onboarding_subscriptions_body),
    ) {
        FilledTonalButton(
            onClick = actions::importSubscriptions,
            enabled = state.subscriptions != ImportOutcome.Working,
        ) {
            Text(stringResource(R.string.onboarding_import_subscriptions))
        }
        Outcome(state.subscriptions, unreadable = stringResource(R.string.import_failed))
    }
    OptionCard(stringResource(R.string.onboarding_saved), stringResource(R.string.onboarding_saved_body)) {
        FilledTonalButton(onClick = actions::importSavedEpisodes, enabled = state.playlists != ImportOutcome.Working) {
            Text(stringResource(R.string.onboarding_import_saved))
        }
        Outcome(state.playlists, unreadable = stringResource(R.string.import_playlists_failed))
    }
    OptionCard(stringResource(R.string.onboarding_address), body = null) {
        var address by rememberSaveable { mutableStateOf("") }
        val working = state.follow == FollowOutcome.Working
        OutlinedTextField(
            value = address,
            onValueChange = { address = it },
            label = { Text(stringResource(R.string.feed_address)) },
            singleLine = true,
            enabled = !working,
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { actions.follow(address) }),
            modifier = Modifier.fillMaxWidth(),
        )
        FilledTonalButton(onClick = { actions.follow(address) }, enabled = address.isNotBlank() && !working) {
            Text(stringResource(R.string.follow))
        }
        when (val follow = state.follow) {
            null -> {
                // nothing followed here yet
            }

            FollowOutcome.Working -> {
                Working()
            }

            is FollowOutcome.Followed -> {
                Note(
                    follow.title?.let { stringResource(R.string.onboarding_followed, it) }
                        ?: stringResource(R.string.onboarding_followed_untitled),
                )
            }

            is FollowOutcome.Failed -> {
                Note(follow.reason, error = true)
            }
        }
    }
    // A second device takes its library from Drive (plan: "or connect Drive and take them from there").
    OptionCard(stringResource(R.string.onboarding_drive), stringResource(R.string.onboarding_drive_body)) {
        val connected = drive.state.connected
        FilledTonalButton(onClick = actions::connectDrive, enabled = !drive.busy && !connected) {
            Text(stringResource(if (drive.unfinished) R.string.drive_finish else R.string.onboarding_connect_drive))
        }
        when {
            drive.busy -> Working(stringResource(R.string.drive_connecting))
            connected -> Note(stringResource(R.string.onboarding_drive_connected))
            drive.connectError != null -> Note(drive.connectError, error = true)
        }
    }
}

@Composable
private fun UpToDateStep(
    setup: SetupStatus,
    actions: OnboardingActions,
) {
    Heading(stringResource(R.string.onboarding_up_to_date), stringResource(R.string.onboarding_up_to_date_body))
    SetupRow(
        title = stringResource(R.string.onboarding_notifications),
        body = stringResource(R.string.onboarding_notifications_body),
        done = setup.notificationsAllowed,
        actionLabel = stringResource(R.string.onboarding_allow),
        onAction = actions::allowNotifications,
    )
    SetupRow(
        title = stringResource(R.string.onboarding_background),
        body = stringResource(R.string.onboarding_background_body),
        done = setup.backgroundUnrestricted,
        actionLabel = stringResource(R.string.onboarding_allow),
        onAction = actions::allowBackground,
    )
    if (setup.samsungSleepingApps) {
        SetupRow(
            title = stringResource(R.string.samsung_sleeping),
            body = stringResource(R.string.onboarding_samsung_body),
            done = setup.samsungStepDone,
            actionLabel = stringResource(R.string.background_card_open_list),
            onAction = actions::openSamsungSleepingApps,
        )
    }
    Text(
        stringResource(R.string.onboarding_later),
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
    )
}

@Composable
private fun Heading(
    title: String,
    body: String,
) {
    Text(title, style = MaterialTheme.typography.headlineMedium, modifier = Modifier.semantics { heading() })
    Text(body, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun OptionCard(
    title: String,
    body: String?,
    content: @Composable () -> Unit,
) {
    OutlinedCard(Modifier.fillMaxWidth()) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(title, style = MaterialTheme.typography.titleMedium)
            body?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            content()
        }
    }
}

/** One thing to allow: its button, or a tick once it is done. */
@Composable
private fun SetupRow(
    title: String,
    body: String,
    done: Boolean,
    actionLabel: String,
    onAction: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall)
            Text(body, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (done) {
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Filled.Check, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                Text(
                    stringResource(R.string.onboarding_done_row),
                    style = MaterialTheme.typography.labelLarge,
                    color = MaterialTheme.colorScheme.primary,
                )
            }
        } else {
            FilledTonalButton(onClick = onAction) { Text(actionLabel) }
        }
    }
}

/** What an import did, under its button; [unreadable] says what a file that could not be read was not. */
@Composable
private fun Outcome(
    outcome: ImportOutcome?,
    unreadable: String,
) {
    when (outcome) {
        null -> {
            // nothing imported yet
        }

        ImportOutcome.Working -> {
            Working()
        }

        is ImportOutcome.Subscriptions -> {
            val result = outcome.result
            Note(stringResource(R.string.import_done, result.subscribed, result.alreadyFollowed, result.failed.size))
        }

        is ImportOutcome.Playlists -> {
            when (val result = outcome.result) {
                is PlaylistImportResult.Imported -> {
                    Note(stringResource(R.string.import_playlists_done, result.added, result.unchanged))
                }

                is PlaylistImportResult.Rejected -> {
                    Note(stringResource(R.string.import_playlists_failed), error = true)
                }

                PlaylistImportResult.Newer -> {
                    Note(stringResource(R.string.import_playlists_newer), error = true)
                }
            }
        }

        ImportOutcome.Unreadable -> {
            Note(unreadable, error = true)
        }
    }
}

@Composable
private fun Working(text: String = stringResource(R.string.onboarding_importing)) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        CircularProgressIndicator(Modifier.size(16.dp), strokeWidth = 2.dp)
        Note(text)
    }
}

@Composable
private fun Note(
    text: String,
    error: Boolean = false,
) {
    Text(
        text,
        style = MaterialTheme.typography.bodyMedium,
        color = if (error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
    )
}
