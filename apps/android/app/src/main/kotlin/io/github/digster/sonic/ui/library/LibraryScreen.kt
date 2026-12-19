package io.github.digster.sonic.ui.library

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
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
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.ui.components.Artwork

/** Every followed show as artwork in a grid; the plus adds one by its address. */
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
    modifier: Modifier = Modifier,
    snackbarHostState: SnackbarHostState = remember { SnackbarHostState() },
) {
    var menuOpen by remember { mutableStateOf(false) }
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
                    }
                },
            )
        },
        floatingActionButton = {
            FloatingActionButton(onClick = onOpenAddShow) {
                Icon(Icons.Filled.Add, contentDescription = stringResource(R.string.add_show))
            }
        },
    ) { padding ->
        PullToRefreshBox(
            isRefreshing = refreshing,
            onRefresh = onRefresh,
            modifier = Modifier.padding(padding).fillMaxSize(),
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
    if (addShow.open) AddShowDialog(addShow, onCloseAddShow, onSubscribe)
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

/** Add a show by its feed address (search arrives with the directory, later in phase 1). */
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
