package io.github.digster.sonic.ui.upnext

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.QueueRow
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.components.OrderedEpisode
import io.github.digster.sonic.ui.components.ReorderableEpisodeList

/**
 * Up Next: what plays after the current episode, in order. Rows reorder and remove
 * as [ReorderableEpisodeList] describes; tapping one plays it now.
 *
 * [rows] is null while the queue loads, so the empty message does not flash.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun UpNextScreen(
    rows: List<QueueRow>?,
    onBack: () -> Unit,
    onPlay: (EpisodeRef) -> Unit,
    onRemove: (EpisodeRef) -> Unit,
    onReorder: (List<EpisodeRef>) -> Unit,
    onClear: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var confirmClear by rememberSaveable { mutableStateOf(false) }
    // Cleared on screen at once, without waiting for the database.
    var cleared by remember(rows) { mutableStateOf(false) }
    val episodes =
        remember(rows, cleared) {
            if (cleared) {
                emptyList()
            } else {
                rows.orEmpty().map {
                    OrderedEpisode(
                        ref = EpisodeRef(it.podcastId, it.guid),
                        title = it.title ?: it.guid,
                        supporting = it.podcastTitle,
                        state = EpisodeState.of(it.positionSec, it.durationSec, it.played),
                        durationSec = it.durationSec,
                        imageUrl = it.imageUrl,
                    )
                }
            }
        }
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.up_next)) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
                actions = {
                    if (episodes.isNotEmpty()) {
                        TextButton(onClick = { confirmClear = true }) { Text(stringResource(R.string.clear_queue)) }
                    }
                },
            )
        },
    ) { padding ->
        if (rows == null) return@Scaffold
        ReorderableEpisodeList(
            episodes = episodes,
            onPlay = { episode, _ -> onPlay(episode.ref) },
            onRemove = onRemove,
            onReorder = onReorder,
            modifier = Modifier.padding(padding),
            empty = {
                Box(Modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                    Text(
                        stringResource(R.string.up_next_empty),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                }
            },
        )
    }

    if (confirmClear) {
        AlertDialog(
            onDismissRequest = { confirmClear = false },
            title = { Text(stringResource(R.string.clear_queue_title)) },
            text = { Text(pluralStringResource(R.plurals.clear_queue_body, episodes.size, episodes.size)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmClear = false
                    cleared = true
                    onClear()
                }) { Text(stringResource(R.string.clear_queue)) }
            },
            dismissButton = {
                TextButton(onClick = { confirmClear = false }) { Text(stringResource(R.string.cancel)) }
            },
        )
    }
}
