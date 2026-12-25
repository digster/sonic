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
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridState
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
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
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
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.material3.pulltorefresh.PullToRefreshDefaults
import androidx.compose.material3.pulltorefresh.rememberPullToRefreshState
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
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.data.db.PlaylistSummary
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.LibrarySort
import io.github.digster.sonic.core.model.SearchTerms
import io.github.digster.sonic.ui.bookmarks.BookmarksRow
import io.github.digster.sonic.ui.components.Artwork
import io.github.digster.sonic.ui.components.EpisodeRowItem
import io.github.digster.sonic.ui.components.NoMatches
import io.github.digster.sonic.ui.components.PullDownSearch
import io.github.digster.sonic.ui.components.PullDownSearchButton
import io.github.digster.sonic.ui.components.SonicIcons
import io.github.digster.sonic.ui.components.rememberPullDownSearchState
import io.github.digster.sonic.ui.components.rememberSearchedGridState
import io.github.digster.sonic.ui.playlist.PlaylistNameDialog
import io.github.digster.sonic.ui.playlist.sourceLabel

/**
 * The library, in three tabs: every followed show as artwork in a grid, inside its
 * folder where it has been put in one, the saved episodes, and the playlists. The
 * plus adds a show by its address or makes a playlist, by tab. The bar and the tabs are all that sits above the
 * content; the search field comes down when the list is pulled past its top,
 * and narrows all three tabs at once.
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
    /** Opens the system's "save as" screen for the subscription list. */
    onExportOpml: () -> Unit = {},
    saved: List<EpisodeRow>? = null,
    onOpenEpisode: (EpisodeRow) -> Unit = {},
    onPlayEpisode: (EpisodeRow) -> Unit = {},
    onEpisodeMore: (EpisodeRow) -> Unit = {},
    /** The episode playing now, for its pause button; null while nothing plays. */
    nowPlaying: EpisodeRef? = null,
    /** Looks for new shows with what was typed here, when the library has none by that name. */
    onSearchDirectory: (String) -> Unit = {},
    onOpenFolder: (String) -> Unit = {},
    onNewFolder: () -> Unit = {},
    /** How many bookmarks there are; their row is above the saved episodes once there is one. */
    bookmarkCount: Int = 0,
    onOpenBookmarks: () -> Unit = {},
    /** How shows and playlists are sorted; null until it is known, and nothing is listed. */
    listing: LibraryListing? = LibraryListing(),
    onSort: (LibrarySort) -> Unit = {},
    snackbarHostState: SnackbarHostState = remember { SnackbarHostState() },
) {
    var menuOpen by remember { mutableStateOf(false) }
    var tab by rememberSaveable { mutableIntStateOf(TAB_SHOWS) }
    var newPlaylist by rememberSaveable { mutableStateOf(false) }
    var confirmExport by rememberSaveable { mutableStateOf(false) }
    val search = rememberPullDownSearchState()
    val terms = search.terms
    val gridState = rememberSearchedGridState(terms)
    val shownShows =
        remember(podcasts, terms, listing) {
            podcasts
                ?.let { if (terms.isEmpty) ShelvedShows.of(it) else ShelvedShows.matching(it, terms) }
                ?.let { listing?.shelved(it) }
        }
    val shownSaved = remember(saved, terms) { saved?.filter { terms.matches(it.title, it.podcastTitle) } }
    val shownPlaylists =
        remember(playlists, terms, listing) {
            playlists?.filter { terms.matches(it.name) }?.let { listing?.playlists(it) }
        }
    // A search is for what it finds; the row would be in the way of it.
    val sortRow: (@Composable () -> Unit)? =
        listing?.sort?.takeIf { terms.isEmpty }?.let { sort -> { SortRow(sort, onSort) } }
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        snackbarHost = { SnackbarHost(snackbarHostState) },
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.library_title)) },
                actions = {
                    PullDownSearchButton(search, stringResource(R.string.library_search))
                    // Saved episodes are added from an episode, not here.
                    if (tab != TAB_SAVED) {
                        val shows = tab == TAB_SHOWS
                        IconButton(onClick = { if (shows) onOpenAddShow() else newPlaylist = true }) {
                            Icon(
                                Icons.Filled.Add,
                                contentDescription =
                                    stringResource(if (shows) R.string.add_show else R.string.new_playlist),
                            )
                        }
                    }
                    IconButton(onClick = { menuOpen = true }) {
                        Icon(Icons.Filled.MoreVert, contentDescription = stringResource(R.string.more))
                    }
                    DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                        // A folder is a name on its shows, so there is none to make without any.
                        if (!podcasts.isNullOrEmpty()) {
                            DropdownMenuItem(text = { Text(stringResource(R.string.new_folder)) }, onClick = {
                                menuOpen = false
                                onNewFolder()
                            })
                        }
                        DropdownMenuItem(text = { Text(stringResource(R.string.import_opml)) }, onClick = {
                            menuOpen = false
                            onImportOpml()
                        })
                        DropdownMenuItem(text = { Text(stringResource(R.string.import_playlists)) }, onClick = {
                            menuOpen = false
                            onImportPlaylists()
                        })
                        if (!podcasts.isNullOrEmpty()) {
                            DropdownMenuItem(text = { Text(stringResource(R.string.export_opml)) }, onClick = {
                                menuOpen = false
                                confirmExport = true
                            })
                        }
                    }
                },
            )
        },
    ) { padding ->
        Column(Modifier.padding(padding).fillMaxSize()) {
            PrimaryTabRow(selectedTabIndex = tab) {
                // While searching, each tab says how much it found, so a match in another one is not missed.
                LibraryTab(R.string.tab_shows, shownShows?.size, terms, tab == TAB_SHOWS) {
                    tab = TAB_SHOWS
                }
                LibraryTab(R.string.tab_saved, shownSaved?.size, terms, tab == TAB_SAVED) { tab = TAB_SAVED }
                LibraryTab(R.string.tab_playlists, shownPlaylists?.size, terms, tab == TAB_PLAYLISTS) {
                    tab = TAB_PLAYLISTS
                }
            }
            val refreshState = rememberPullToRefreshState()
            PullToRefreshBox(
                isRefreshing = refreshing,
                onRefresh = onRefresh,
                state = refreshState,
                indicator = {
                    // Below the search field, which a pull brings out first.
                    PullToRefreshDefaults.Indicator(
                        state = refreshState,
                        isRefreshing = refreshing,
                        modifier = Modifier.align(Alignment.TopCenter).offset { IntOffset(0, search.shownPx) },
                    )
                },
                modifier = Modifier.fillMaxSize(),
            ) {
                PullDownSearch(search, stringResource(R.string.library_search)) {
                    val noMatches: @Composable () -> Unit = { NoMatches(search.text) }
                    when (tab) {
                        TAB_PLAYLISTS -> {
                            PlaylistList(
                                shownPlaylists,
                                onOpenPlaylist,
                                noMatches.takeIf { !playlists.isNullOrEmpty() },
                                sortRow,
                            )
                        }

                        TAB_SAVED -> {
                            SavedList(
                                shownSaved,
                                nowPlaying,
                                onOpenEpisode,
                                onPlayEpisode,
                                onEpisodeMore,
                                noMatches.takeIf { !saved.isNullOrEmpty() },
                                // A search is for saved episodes; the row would be in the way of what it found.
                                bookmarks =
                                    if (bookmarkCount > 0 && terms.isEmpty) {
                                        { BookmarksRow(bookmarkCount, onOpenBookmarks) }
                                    } else {
                                        null
                                    },
                            )
                        }

                        else -> {
                            ShowGrid(shownShows, gridState, onOpenShow, onOpenFolder, sortRow) {
                                if (podcasts.isNullOrEmpty()) {
                                    EmptyLibrary()
                                } else {
                                    NoMatches(search.text) {
                                        TextButton(onClick = { onSearchDirectory(search.text.trim()) }) {
                                            Text(
                                                stringResource(R.string.library_search_directory, search.text.trim()),
                                                textAlign = TextAlign.Center,
                                            )
                                        }
                                    }
                                }
                            }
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
    if (confirmExport) {
        // Said before the file is there: nothing tells Sonic which feeds are private.
        AlertDialog(
            onDismissRequest = { confirmExport = false },
            title = { Text(stringResource(R.string.export_opml_title)) },
            text = { Text(stringResource(R.string.export_opml_body)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmExport = false
                    onExportOpml()
                }) { Text(stringResource(R.string.export_opml_confirm)) }
            },
            dismissButton = {
                TextButton(onClick = { confirmExport = false }) { Text(stringResource(R.string.cancel)) }
            },
        )
    }
}

// The plan's order: shows, then saved episodes ("a filter in Library"), then playlists.
private const val TAB_SHOWS = 0
private const val TAB_SAVED = 1
private const val TAB_PLAYLISTS = 2

/** A tab, with how many of its items match while [terms] has any. */
@Composable
private fun LibraryTab(
    label: Int,
    count: Int?,
    terms: SearchTerms,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val name = stringResource(label)
    Tab(
        selected = selected,
        onClick = onClick,
        text = { Text(if (terms.isEmpty || count == null) name else "$name · $count", maxLines = 1) },
    )
}

/**
 * The folders and the shows that are in none, as tiles, under the [sortRow]; [empty] when
 * there is nothing to show.
 */
@Composable
private fun ShowGrid(
    shows: List<ShelfItem>?,
    state: LazyGridState,
    onOpenShow: (String) -> Unit,
    onOpenFolder: (String) -> Unit,
    sortRow: (@Composable () -> Unit)?,
    empty: @Composable () -> Unit,
) {
    when {
        shows == null -> {
            // still loading: show nothing rather than a flash of the empty state
        }

        shows.isEmpty() -> {
            empty()
        }

        else -> {
            // The row brings some room of its own.
            val top = if (sortRow != null) 4.dp else 16.dp
            LazyVerticalGrid(
                columns = GridCells.Adaptive(minSize = 104.dp),
                state = state,
                contentPadding = PaddingValues(start = 16.dp, top = top, end = 16.dp, bottom = 16.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp),
                modifier = Modifier.fillMaxSize(),
            ) {
                if (sortRow != null) item(key = "sort", span = { GridItemSpan(maxLineSpan) }) { sortRow() }
                items(shows, key = { it.key }) { item ->
                    when (item) {
                        is ShelfItem.Folder -> FolderTile(item.folder, onClick = { onOpenFolder(item.folder.name) })
                        is ShelfItem.Show -> ShowTile(item.show, onClick = { onOpenShow(item.show.id) })
                    }
                }
            }
        }
    }
}

/**
 * Saved episodes, most recently saved first, under the row that opens the
 * [bookmarks]; [noMatches] when there are some, but none to show.
 */
@Composable
private fun SavedList(
    saved: List<EpisodeRow>?,
    nowPlaying: EpisodeRef?,
    onOpen: (EpisodeRow) -> Unit,
    onPlay: (EpisodeRow) -> Unit,
    onMore: (EpisodeRow) -> Unit,
    noMatches: (@Composable () -> Unit)?,
    bookmarks: (@Composable () -> Unit)?,
) {
    when {
        saved == null -> {
            // still loading
        }

        saved.isEmpty() && noMatches != null -> {
            noMatches()
        }

        saved.isEmpty() -> {
            Column(Modifier.fillMaxSize()) {
                bookmarks?.invoke()
                Box(Modifier.weight(1f).fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                    Text(
                        stringResource(R.string.saved_empty),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                }
            }
        }

        else -> {
            LazyColumn(Modifier.fillMaxSize()) {
                if (bookmarks != null) item(key = "bookmarks") { bookmarks() }
                items(saved, key = { "${it.podcastId}/${it.guid}" }) { row ->
                    EpisodeRowItem(row, nowPlaying == EpisodeRef(row.podcastId, row.guid), onOpen, onPlay, onMore)
                }
            }
        }
    }
}

/**
 * Playlists under the [sortRow], each with its size and where it came from; [noMatches] as
 * for [SavedList].
 */
@Composable
private fun PlaylistList(
    playlists: List<PlaylistSummary>?,
    onOpen: (String) -> Unit,
    noMatches: (@Composable () -> Unit)?,
    sortRow: (@Composable () -> Unit)?,
) {
    when {
        playlists == null -> {
            // still loading
        }

        playlists.isEmpty() && noMatches != null -> {
            noMatches()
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
            LazyColumn(
                Modifier.fillMaxSize(),
                contentPadding = PaddingValues(top = if (sortRow != null) 4.dp else 8.dp, bottom = 8.dp),
            ) {
                if (sortRow != null) {
                    item(key = "sort") { Box(Modifier.padding(horizontal = 16.dp)) { sortRow() } }
                }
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
internal fun ShowTile(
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
