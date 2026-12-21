package io.github.digster.sonic.ui.library

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LargeTopAppBar
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.PrimaryTabRow
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Tab
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.data.db.PlaylistSummary
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.components.Artwork
import io.github.digster.sonic.ui.components.EpisodeRowItem
import io.github.digster.sonic.ui.components.SonicIcons
import io.github.digster.sonic.ui.playlist.PlaylistNameDialog
import io.github.digster.sonic.ui.playlist.sourceLabel

/**
 * The library, in three tabs: every followed show as artwork in a grid, the
 * saved episodes, and the playlists. The plus adds a show by its address or makes a playlist, by tab.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun LibraryScreen(
    podcasts: List<PodcastEntity>?,
    refreshing: Boolean,
    addShow: AddShowState,
    onRefresh: () -> Unit,
    onOpenShow: (String) -> Unit,
    onOpenAddShow: () -> Unit,
    onCloseAddShow: () -> Unit,
    onSubscribe: (String) -> Unit,
    onImportOpml: () -> Unit,
    playlists: List<PlaylistSummary>?,
    onOpenPlaylist: (String) -> Unit,
    onCreatePlaylist: (String) -> Unit,
    onImportPlaylists: () -> Unit,
    modifier: Modifier = Modifier,
    saved: List<EpisodeRow>? = null,
    onOpenEpisode: (EpisodeRow) -> Unit = {},
    onPlayEpisode: (EpisodeRow) -> Unit = {},
    onEpisodeMore: (EpisodeRow) -> Unit = {},
    /** The episode playing now, for its pause button; null while nothing plays. */
    nowPlaying: EpisodeRef? = null,
    snackbarHostState: SnackbarHostState = remember { SnackbarHostState() },
) {
    var menuOpen by remember { mutableStateOf(false) }
    var tab by rememberSaveable { mutableIntStateOf(TAB_SHOWS) }
    var newPlaylist by rememberSaveable { mutableStateOf(false) }
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        snackbarHost = { SnackbarHost(snackbarHostState) },
        topBar = {
            LargeTopAppBar(
                title = { Text(stringResource(R.string.library_title)) },
                actions = {
                    IconButton(onClick = { menuOpen = true }) {
                        Icon(Icons.Filled.MoreVert, contentDescription = stringResource(R.string.more))
                    }
                    DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                        DropdownMenuItem(text = { Text(stringResource(R.string.import_opml)) }, onClick = {
                            menuOpen = false
                            onImportOpml()
                        })
                        DropdownMenuItem(text = { Text(stringResource(R.string.import_playlists)) }, onClick = {
                            menuOpen = false
                            onImportPlaylists()
                        })
                    }
                },
            )
        },
        floatingActionButton = {
            when (tab) {
                TAB_SHOWS -> {
                    FloatingActionButton(onClick = onOpenAddShow) {
                        Icon(Icons.Filled.Add, contentDescription = stringResource(R.string.add_show))
                    }
                }

                TAB_PLAYLISTS -> {
                    FloatingActionButton(onClick = { newPlaylist = true }) {
                        Icon(Icons.Filled.Add, contentDescription = stringResource(R.string.new_playlist))
                    }
                }

                else -> {
                    // saved episodes are added from an episode, not here
                }
            }
        },
    ) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            PrimaryTabRow(selectedTabIndex = tab) {
                Tab(
                    selected = tab == TAB_SHOWS,
                    onClick = { tab = TAB_SHOWS },
                    text = { Text(stringResource(R.string.tab_shows)) },
                )
                Tab(
                    selected = tab == TAB_SAVED,
                    onClick = { tab = TAB_SAVED },
                    text = { Text(stringResource(R.string.tab_saved)) },
                )
                Tab(
                    selected = tab == TAB_PLAYLISTS,
                    onClick = { tab = TAB_PLAYLISTS },
                    text = { Text(stringResource(R.string.tab_playlists)) },
                )
            }
            if (tab == TAB_PLAYLISTS) {
                PlaylistList(playlists, onOpenPlaylist)
                return@Column
            }
            if (tab == TAB_SAVED) {
                SavedList(saved, nowPlaying, onOpenEpisode, onPlayEpisode, onEpisodeMore)
                return@Column
            }
            PullToRefreshBox(
                isRefreshing = refreshing,
                onRefresh = onRefresh,
                modifier = Modifier.fillMaxSize(),
            ) {
                when {
                    podcasts == null -> {
                        // still loading: show nothing rather than a flash of the empty state
                    }

                    podcasts.isEmpty() -> {
                        EmptyLibrary()
                    }

                    else -> {
                        LazyVerticalGrid(
                            columns = GridCells.Adaptive(minSize = 104.dp),
                            contentPadding = PaddingValues(16.dp),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalArrangement = Arrangement.spacedBy(16.dp),
                        ) {
                            items(
                                podcasts,
                                key = { it.id },
                            ) { podcast -> ShowTile(podcast, onClick = { onOpenShow(podcast.id) }) }
                        }
                    }
                }
            }
        }
    }
    if (addShow.open) AddShowDialog(addShow, onCloseAddShow, onSubscribe)
    if (newPlaylist) {
        PlaylistNameDialog(
            title = stringResource(R.string.new_playlist),
            confirmLabel = stringResource(R.string.create),
            onConfirm = {
                newPlaylist = false
                onCreatePlaylist(it)
            },
            onDismiss = { newPlaylist = false },
        )
    }
}

// The plan's order: shows, then saved episodes ("a filter in Library"), then playlists.
private const val TAB_SHOWS = 0
private const val TAB_SAVED = 1
private const val TAB_PLAYLISTS = 2

/** Saved episodes, most recently saved first. */
@Composable
private fun SavedList(
    saved: List<EpisodeRow>?,
    nowPlaying: EpisodeRef?,
    onOpen: (EpisodeRow) -> Unit,
    onPlay: (EpisodeRow) -> Unit,
    onMore: (EpisodeRow) -> Unit,
) {
    when {
        saved == null -> {
            // still loading
        }

        saved.isEmpty() -> {
            Box(Modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                Text(
                    stringResource(R.string.saved_empty),
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
            }
        }

        else -> {
            LazyColumn(Modifier.fillMaxSize()) {
                items(saved, key = { "${it.podcastId}/${it.guid}" }) { row ->
                    EpisodeRowItem(row, nowPlaying == EpisodeRef(row.podcastId, row.guid), onOpen, onPlay, onMore)
                }
            }
        }
    }
}

/** Playlists by name, each with its size and where it came from. */
@Composable
private fun PlaylistList(
    playlists: List<PlaylistSummary>?,
    onOpen: (String) -> Unit,
) {
    when {
        playlists == null -> {
            // still loading
        }

        playlists.isEmpty() -> {
            Box(Modifier.fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                Text(
                    stringResource(R.string.playlists_empty),
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
            }
        }

        else -> {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(vertical = 8.dp)) {
                items(playlists, key = { it.id }) { playlist ->
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .clickable { onOpen(playlist.id) }
                            .padding(horizontal = 16.dp, vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Box(
                            Modifier
                                .size(48.dp)
                                .clip(RoundedCornerShape(6.dp))
                                .background(MaterialTheme.colorScheme.secondaryContainer),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                SonicIcons.QueueMusic,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSecondaryContainer,
                            )
                        }
                        Column(Modifier.weight(1f)) {
                            Text(
                                playlist.name,
                                style = MaterialTheme.typography.titleSmall,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            val count =
                                pluralStringResource(R.plurals.episode_count, playlist.itemCount, playlist.itemCount)
                            Text(
                                listOfNotNull(count, playlist.source?.let(::sourceLabel)).joinToString(" · "),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ShowTile(
    podcast: PodcastEntity,
    onClick: () -> Unit,
) {
    Column(Modifier.clickable(onClick = onClick), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Artwork(podcast.imageUrl, modifier = Modifier.fillMaxWidth())
        Text(
            podcast.title ?: podcast.feedUrl,
            style = MaterialTheme.typography.labelLarge,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun EmptyLibrary() {
    Column(
        Modifier.fillMaxSize().padding(32.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(stringResource(R.string.home_empty_title), style = MaterialTheme.typography.titleLarge)
        Text(
            stringResource(R.string.library_empty_body),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
    }
}

/** Add a show by its feed address; the Search tab finds shows by name or by a pasted link. */
@Composable
private fun AddShowDialog(
    state: AddShowState,
    onDismiss: () -> Unit,
    onSubscribe: (String) -> Unit,
) {
    var address by rememberSaveable { mutableStateOf("") }
    AlertDialog(
        onDismissRequest = { if (!state.working) onDismiss() },
        title = { Text(stringResource(R.string.add_show)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = address,
                    onValueChange = { address = it },
                    label = { Text(stringResource(R.string.feed_address)) },
                    singleLine = true,
                    enabled = !state.working,
                    isError = state.error != null,
                    supportingText = state.error?.let { { Text(it) } },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Done),
                    modifier = Modifier.fillMaxWidth(),
                )
                if (state.working) Box(Modifier.fillMaxWidth()) { LinearProgressIndicator(Modifier.fillMaxWidth()) }
            }
        },
        confirmButton = {
            TextButton(onClick = { onSubscribe(address) }, enabled = address.isNotBlank() && !state.working) {
                Text(stringResource(R.string.follow))
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, enabled = !state.working) { Text(stringResource(R.string.cancel)) }
        },
    )
}
