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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.PlaylistEntity
import io.github.digster.sonic.core.data.db.PlaylistItemRow
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.components.EpisodeListItem
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.components.NoMatches
import io.github.digster.sonic.ui.components.OrderedEpisode
import io.github.digster.sonic.ui.components.PullDownSearch
import io.github.digster.sonic.ui.components.PullDownSearchButton
import io.github.digster.sonic.ui.components.PullDownSearchState
import io.github.digster.sonic.ui.components.ReorderableEpisodeList
import io.github.digster.sonic.ui.components.rememberPullDownSearchState

/** What the playlist screen can ask for. */
interface PlaylistActions {
    /** Plays [first] now and puts [following] at the front of Up Next. */
    fun play(
        first: EpisodeRef,
        following: List<EpisodeRef>,
    )

    /** Pauses the episode playing now. */
    fun pause()

    /** Opens the episode's page. */
    fun open(ref: EpisodeRef)

    fun remove(ref: EpisodeRef)

    fun reorder(order: List<EpisodeRef>)

    fun rename(name: String)

    fun delete()
}

/**
 * One playlist: its episodes in play order, to reorder, prune and play through.
 * A tap opens an episode. "Play all", or an episode's round button, plays from
 * there to the end: the rest go to the front of Up Next, ahead of anything
 * already queued, which stays. Pulling down brings out a field that searches the
 * playlist; what it finds plays on through the whole list, but cannot be moved,
 * since its neighbours are not all there to move it between.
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
    /** The episode playing now, for its pause button; null while nothing plays. */
    nowPlaying: EpisodeRef? = null,
) {
    val search = rememberPullDownSearchState()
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
                    show = it.podcastTitle,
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
                    PullDownSearchButton(search, stringResource(R.string.playlist_search))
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
        val play = { episode: OrderedEpisode, following: List<OrderedEpisode> ->
            if (episode.ref == nowPlaying) {
                actions.pause()
            } else {
                actions.play(episode.ref, following.map { it.ref })
            }
        }
        PullDownSearch(search, stringResource(R.string.playlist_search), Modifier.padding(padding).fillMaxSize()) {
            if (!search.terms.isEmpty) {
                FoundEpisodes(episodes, search, nowPlaying, onOpen = actions::open, onPlay = play)
                return@PullDownSearch
            }
            ReorderableEpisodeList(
                episodes = episodes,
                onPlay = play,
                onRemove = actions::remove,
                onReorder = actions::reorder,
                onOpen = actions::open,
                nowPlaying = nowPlaying,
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

/** The playlist's episodes that match the search, by their title or their show's. */
@Composable
private fun FoundEpisodes(
    episodes: List<OrderedEpisode>,
    search: PullDownSearchState,
    nowPlaying: EpisodeRef?,
    onOpen: (EpisodeRef) -> Unit,
    onPlay: (episode: OrderedEpisode, following: List<OrderedEpisode>) -> Unit,
) {
    val terms = search.terms
    val found = remember(episodes, terms) { episodes.filter { terms.matches(it.title, it.show) } }
    if (found.isEmpty()) {
        NoMatches(search.text)
        return
    }
    LazyColumn(Modifier.fillMaxSize()) {
        items(found, key = { it.key }) { episode ->
            val play = {
                val after = episodes.dropWhile { it.ref != episode.ref }.drop(1)
                onPlay(episode, after.filter { it.playable })
            }
            EpisodeListItem(
                title = episode.title,
                supporting = episode.supporting,
                state = episode.state,
                durationSec = episode.durationSec,
                imageUrl = episode.imageUrl,
                onClick = { onOpen(episode.ref) },
                onPlay = play.takeIf { episode.playable },
                playing = nowPlaying == episode.ref,
                modifier = Modifier.alpha(if (episode.playable) 1f else 0.5f),
            )
        }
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
