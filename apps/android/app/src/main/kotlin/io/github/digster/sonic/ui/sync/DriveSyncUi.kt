package io.github.digster.sonic.ui.sync

import android.text.format.DateUtils
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import io.github.digster.sonic.core.data.sync.SyncCounts
import io.github.digster.sonic.core.data.sync.SyncIssue
import io.github.digster.sonic.core.data.sync.SyncReport
import io.github.digster.sonic.sync.SyncProblem
import io.github.digster.sonic.sync.SyncStatus

/** What the Drive sync controls can ask for. */
interface DriveSyncActions {
    /** Starts connecting, or finishes a connect that was cut short, or signs in again. */
    fun connect()

    fun syncNow()

    fun disconnect()

    fun confirmFirstMerge()

    fun cancelFirstMerge()

    /** The owner's answer to an issue (see SyncCoordinator.resolve). */
    fun resolve(
        issue: SyncIssue,
        accept: Boolean,
    )
}

/**
 * Settings' Google Drive section (plan, "Sync and refresh" mockup): the
 * switch that connects and disconnects, the account, when sync last ran with
 * Sync now, and anything that needs the owner, each with its own action.
 */
@Composable
fun DriveSyncSection(
    status: SyncStatus,
    actions: DriveSyncActions,
    nowMillis: () -> Long = System::currentTimeMillis,
) {
    var confirmingOff by rememberSaveable { mutableStateOf(false) }
    val state = status.state
    val on = state.folderId != null
    Row(
        Modifier
            .fillMaxWidth()
            .toggleable(
                value = on,
                enabled = !status.busy,
                role = Role.Switch,
                onValueChange = { if (it) actions.connect() else confirmingOff = true },
            ).padding(horizontal = 16.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(stringResource(R.string.drive_sync), style = MaterialTheme.typography.bodyLarge)
            Text(
                when {
                    !on -> stringResource(R.string.drive_sync_off_body)
                    state.account != null -> stringResource(R.string.drive_signed_in_as, state.account)
                    else -> stringResource(R.string.drive_signed_in)
                },
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Switch(checked = on, onCheckedChange = null, enabled = !status.busy)
    }

    status.connectError?.let { Message(it, error = true) }
    if (!on &&
        state.problem == SyncProblem.FOLDER_GONE
    ) {
        Message(stringResource(R.string.drive_problem_folder_gone), error = true)
    }

    when {
        status.busy && !state.connected -> {
            Progress(stringResource(R.string.drive_connecting))
        }

        status.unfinished -> {
            Message(stringResource(R.string.drive_finish_connecting), error = false)
            ActionRow { FilledTonalButton(onClick = actions::connect) { Text(stringResource(R.string.drive_finish)) } }
        }

        state.connected -> {
            Row(
                Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    state.lastSyncAt?.let {
                        stringResource(
                            R.string.drive_last_synced,
                            DateUtils.getRelativeTimeSpanString(it, nowMillis(), DateUtils.MINUTE_IN_MILLIS).toString(),
                        )
                    } ?: stringResource(R.string.drive_never_synced),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.weight(1f),
                )
                if (status.busy) {
                    CircularProgressIndicator(Modifier.padding(horizontal = 16.dp).size(20.dp), strokeWidth = 2.dp)
                } else {
                    TextButton(onClick = actions::syncNow) { Text(stringResource(R.string.drive_sync_now)) }
                }
            }
            problemText(state.problem, state.problemDetail)?.let {
                Message(
                    it,
                    error =
                        state.problem != SyncProblem.OFFLINE,
                )
            }
            if (state.problem == SyncProblem.SIGN_IN) {
                ActionRow {
                    FilledTonalButton(onClick = actions::connect) { Text(stringResource(R.string.drive_sign_in_again)) }
                }
            }
            state.issues.forEach { IssueRow(it, actions) }
            Column(
                Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(stringResource(R.string.drive_what_syncs), style = MaterialTheme.typography.bodyLarge)
                Text(
                    stringResource(R.string.drive_what_syncs_body),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }

    if (confirmingOff) {
        AlertDialog(
            onDismissRequest = { confirmingOff = false },
            title = { Text(stringResource(R.string.drive_turn_off_title)) },
            text = { Text(stringResource(R.string.drive_turn_off_body)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmingOff = false
                    actions.disconnect()
                }) { Text(stringResource(R.string.drive_turn_off)) }
            },
            dismissButton = {
                TextButton(
                    onClick = { confirmingOff = false },
                ) { Text(stringResource(R.string.cancel)) }
            },
        )
    }
}

/** One issue sync left for the owner, with its answers. */
@Composable
private fun IssueRow(
    issue: SyncIssue,
    actions: DriveSyncActions,
) {
    Message(issueText(issue), error = true)
    when (issue) {
        is SyncIssue.Unreadable -> {
            ActionRow {
                FilledTonalButton(onClick = { actions.resolve(issue, accept = true) }) {
                    Text(stringResource(R.string.drive_issue_replace))
                }
            }
        }

        is SyncIssue.EmptyLibrary -> {
            ActionRow {
                TextButton(onClick = { actions.resolve(issue, accept = true) }) {
                    Text(stringResource(R.string.drive_issue_unfollow_all))
                }
                FilledTonalButton(onClick = { actions.resolve(issue, accept = false) }) {
                    Text(stringResource(R.string.drive_issue_keep_shows))
                }
            }
        }

        is SyncIssue.Newer, is SyncIssue.CannotWrite -> {
            // Settled by updating Sonic: nothing to press.
        }
    }
}

@Composable
private fun issueText(issue: SyncIssue): String =
    when (issue) {
        is SyncIssue.Newer -> {
            stringResource(R.string.drive_issue_newer, issue.fileName)
        }

        is SyncIssue.Unreadable -> {
            stringResource(R.string.drive_issue_unreadable, issue.fileName)
        }

        is SyncIssue.EmptyLibrary -> {
            pluralStringResource(
                R.plurals.drive_issue_empty_library,
                issue.showsHere,
                issue.showsHere,
            )
        }

        is SyncIssue.CannotWrite -> {
            stringResource(R.string.drive_issue_cannot_write, issue.fileName, issue.reason)
        }
    }

@Composable
private fun problemText(
    problem: SyncProblem?,
    detail: String?,
): String? =
    when (problem) {
        null -> null
        SyncProblem.SIGN_IN -> stringResource(R.string.drive_problem_sign_in)
        SyncProblem.FOLDER_GONE -> stringResource(R.string.drive_problem_folder_gone)
        SyncProblem.API_OFF -> stringResource(R.string.drive_problem_api_off)
        SyncProblem.DRIVE_FULL -> stringResource(R.string.drive_problem_full)
        SyncProblem.OFFLINE -> stringResource(R.string.drive_problem_offline)
        SyncProblem.REFUSED -> stringResource(R.string.drive_problem_refused, detail.orEmpty())
    }

/**
 * What Home shows when sync waits for the owner: a lapsed sign-in, a
 * question about Drive's data, or a stopped sync. Null when nothing does.
 */
@Composable
fun driveAttention(status: SyncStatus): String? {
    val state = status.state
    if (status.firstMerge != null) return stringResource(R.string.drive_merge_title)
    if (state.folderId == null) {
        return if (state.problem ==
            SyncProblem.FOLDER_GONE
        ) {
            stringResource(R.string.drive_problem_folder_gone)
        } else {
            null
        }
    }
    state.issues.firstOrNull { it is SyncIssue.EmptyLibrary || it is SyncIssue.Unreadable }?.let {
        return issueText(
            it,
        )
    }
    return when (state.problem) {
        SyncProblem.SIGN_IN, SyncProblem.API_OFF, SyncProblem.DRIVE_FULL -> {
            problemText(
                state.problem,
                state.problemDetail,
            )
        }

        else -> {
            null
        }
    }
}

/** Home's card for [driveAttention]: it says what is wrong and leads to Settings. */
@Composable
fun DriveAttentionCard(
    message: String,
    onOpenSettings: () -> Unit,
    modifier: Modifier = Modifier,
) {
    OutlinedCard(modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.drive_card_title), style = MaterialTheme.typography.titleMedium)
            Text(
                message,
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                FilledTonalButton(onClick = onOpenSettings) { Text(stringResource(R.string.drive_open_settings)) }
            }
        }
    }
}

/**
 * The first merge with a folder that already has a library, while this device
 * has one too: what each side gains, and Merge or Cancel. Shown wherever the
 * owner connected from (Settings, onboarding).
 */
@Composable
fun FirstMergeDialog(
    report: SyncReport,
    onMerge: () -> Unit,
    onCancel: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onCancel,
        title = { Text(stringResource(R.string.drive_merge_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(stringResource(R.string.drive_merge_body))
                Text(stringResource(R.string.drive_merge_here, countsText(report.addedHere)))
                Text(stringResource(R.string.drive_merge_to_drive, countsText(report.addedToDrive)))
            }
        },
        confirmButton = { TextButton(onClick = onMerge) { Text(stringResource(R.string.drive_merge)) } },
        dismissButton = { TextButton(onClick = onCancel) { Text(stringResource(R.string.cancel)) } },
    )
}

/** "3 shows, 1 saved episode, progress for 40 episodes", or "nothing new". */
@Composable
fun countsText(counts: SyncCounts): String {
    val parts =
        listOfNotNull(
            counts.shows.takeIf { it > 0 }?.let { pluralStringResource(R.plurals.sync_shows, it, it) },
            counts.savedEpisodes.takeIf { it > 0 }?.let { pluralStringResource(R.plurals.sync_saved, it, it) },
            counts.playlists.takeIf { it > 0 }?.let { pluralStringResource(R.plurals.sync_playlists, it, it) },
            counts.bookmarks.takeIf { it > 0 }?.let { pluralStringResource(R.plurals.sync_bookmarks, it, it) },
            counts.progress.takeIf { it > 0 }?.let { pluralStringResource(R.plurals.sync_progress, it, it) },
            counts.historyEntries.takeIf { it > 0 }?.let { pluralStringResource(R.plurals.sync_history, it, it) },
        )
    return if (parts.isEmpty()) stringResource(R.string.drive_merge_nothing) else parts.joinToString(", ")
}

@Composable
private fun Message(
    text: String,
    error: Boolean,
) {
    Text(
        text,
        style = MaterialTheme.typography.bodyMedium,
        color = if (error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
    )
}

@Composable
private fun Progress(text: String) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
        Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun ActionRow(content: @Composable () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
    ) { content() }
}
