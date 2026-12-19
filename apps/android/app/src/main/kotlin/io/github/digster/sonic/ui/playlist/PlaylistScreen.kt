package io.github.digster.sonic.ui.playlist

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.PlaylistEntity
import io.github.digster.sonic.core.data.db.PlaylistItemRow
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.components.OrderedEpisode
import io.github.digster.sonic.ui.components.ReorderableEpisodeList

/** What the playlist screen can ask for. */
interface PlaylistActions {
    /** Plays [first] now and puts [following] at the front of Up Next. */
    fun play(
        first: EpisodeRef,
        following: List<EpisodeRef>,
    )

    fun remove(ref: EpisodeRef)

    fun reorder(order: List<EpisodeRef>)

    fun rename(name: String)

    fun delete()
}

/**
 * One playlist: its episodes in play order, to reorder, prune and play through.
 * "Play all", or a tap on an episode, plays from there to the end: the rest go
 * to the front of Up Next, ahead of anything already queued, which stays.
 *
 * [playlist] and [items] are null while loading.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlaylistScreen(
    playlist: PlaylistEntity?,
    items: List<PlaylistItemRow>?,
    actions: PlaylistActions,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var menuOpen by remember { mutableStateOf(false) }
    var renaming by rememberSaveable { mutableStateOf(false) }
    var confirmDelete by rememberSaveable { mutableStateOf(false) }
    val followToPlay = stringResource(R.string.follow_to_play)
    val episodes =
        remember(items, followToPlay) {
            items.orEmpty().map {
                OrderedEpisode(
                    ref = EpisodeRef(it.podcastId, it.guid),
                    title = it.title ?: it.guid,
                    supporting = if (it.playable) it.podcastTitle else followToPlay,
                    state = EpisodeState.of(it.positionSec, it.durationSec, it.played),
                    durationSec = it.durationSec,
                    imageUrl = it.imageUrl,
                    playable = it.playable,
                )
            }
        }
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = {
                    Text(playlist?.name.orEmpty(), maxLines = 1, overflow = TextOverflow.Ellipsis)
                },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
                actions = {
                    if (playlist == null) return@TopAppBar
                    IconButton(onClick = { menuOpen = true }) {
                        Icon(Icons.Filled.MoreVert, contentDescription = stringResource(R.string.more))
                    }
                    DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                        DropdownMenuItem(text = { Text(stringResource(R.string.rename)) }, onClick = {
                            menuOpen = false
                            renaming = true
                        })
                        DropdownMenuItem(text = { Text(stringResource(R.string.delete)) }, onClick = {
                            menuOpen = false
                            confirmDelete = true
                        })
                    }
                },
            )
        },
    ) { padding ->
        if (playlist == null || items == null) return@Scaffold
        ReorderableEpisodeList(
            episodes = episodes,
            onPlay = { episode, following -> actions.play(episode.ref, following.map { it.ref }) },
            onRemove = actions::remove,
            onReorder = actions::reorder,
            modifier = Modifier.padding(padding),
            empty = {
                Box(Modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                    Text(
                        stringResource(R.string.playlist_empty),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                }
            },
            header = {
                item(key = "header") {
                    PlaylistHeader(
                        playlist = playlist,
                        count = episodes.size,
                        canPlay = episodes.any { it.playable },
                        onPlayAll = {
                            val playable = episodes.filter { it.playable }.map { it.ref }
                            actions.play(playable.first(), playable.drop(1))
                        },
                    )
                }
            },
        )
    }

    if (renaming && playlist != null) {
        PlaylistNameDialog(
            title = stringResource(R.string.rename_playlist),
            confirmLabel = stringResource(R.string.rename),
            initial = playlist.name,
            onConfirm = {
                renaming = false
                actions.rename(it)
            },
            onDismiss = { renaming = false },
        )
    }
    if (confirmDelete && playlist != null) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            title = { Text(stringResource(R.string.delete_playlist_title, playlist.name)) },
            text = { Text(stringResource(R.string.delete_playlist_body)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = false
                    actions.delete()
                }) { Text(stringResource(R.string.delete)) }
            },
            dismissButton = {
                TextButton(onClick = { confirmDelete = false }) { Text(stringResource(R.string.cancel)) }
            },
        )
    }
}

/** Size, where it came from, and Play all. */
@Composable
private fun PlaylistHeader(
    playlist: PlaylistEntity,
    count: Int,
    canPlay: Boolean,
    onPlayAll: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(
                pluralStringResource(R.plurals.episode_count, count, count),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            playlist.source?.let { source ->
                Text(
                    stringResource(R.string.imported_from, sourceLabel(source)),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
        FilledTonalButton(
            onClick = onPlayAll,
            enabled = canPlay,
            contentPadding = ButtonDefaults.ButtonWithIconContentPadding,
        ) {
            Icon(Icons.Filled.PlayArrow, contentDescription = null, modifier = Modifier.size(ButtonDefaults.IconSize))
            Text(stringResource(R.string.play_all), Modifier.padding(start = ButtonDefaults.IconSpacing))
        }
    }
}

/** "spotify" → "Spotify": the contract's source tags are lowercase words joined by hyphens. */
internal fun sourceLabel(source: String): String =
    source.split('-').joinToString(" ") { word -> word.replaceFirstChar { it.uppercaseChar() } }
