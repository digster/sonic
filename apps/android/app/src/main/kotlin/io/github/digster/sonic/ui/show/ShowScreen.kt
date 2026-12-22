package io.github.digster.sonic.ui.show

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.fromHtml
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.ShowSettings
import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.ProgressEntity
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.components.Artwork
import io.github.digster.sonic.ui.components.EpisodeListItem
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.components.Formatting
import io.github.digster.sonic.ui.components.NoMatches
import io.github.digster.sonic.ui.components.PullDownSearch
import io.github.digster.sonic.ui.components.PullDownSearchButton
import io.github.digster.sonic.ui.components.rememberPullDownSearchState
import io.github.digster.sonic.ui.components.rememberSearchedListState
import io.github.digster.sonic.ui.library.MoveToFolderDialog
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/** An episode with its listening state, as the show page lists it. */
data class ShowEpisode(
    val episode: EpisodeEntity,
    val state: EpisodeState,
)

data class ShowUiState(
    val podcast: PodcastEntity?,
    val episodes: List<ShowEpisode>,
)

class ShowViewModel(
    private val podcastId: String,
    private val library: LibraryRepository,
) : ViewModel() {
    val state: StateFlow<ShowUiState?> =
        combine(
            library.observePodcast(podcastId),
            library.observeEpisodes(podcastId),
            library.observeProgress(podcastId),
        ) { podcast, episodes, progress ->
            val byGuid: Map<String, ProgressEntity> = progress.associateBy { it.episodeGuid }
            ShowUiState(
                podcast,
                episodes.map { episode ->
                    val p = byGuid[episode.guid]
                    ShowEpisode(
                        episode,
                        EpisodeState.of(p?.positionSec, p?.durationSec ?: episode.durationSec, p?.played),
                    )
                },
            )
        }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    fun unfollow(onDone: () -> Unit) {
        viewModelScope.launch {
            library.unsubscribe(podcastId)
            onDone()
        }
    }
}

/**
 * A show: its artwork and details, then its episodes, newest first. Pulling
 * down brings out a field that searches the episodes by title; while it holds
 * anything, what it found takes the whole page.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ShowScreen(
    state: ShowUiState?,
    onBack: () -> Unit,
    onUnfollow: () -> Unit,
    onEpisode: (EpisodeEntity) -> Unit,
    modifier: Modifier = Modifier,
    onEpisodeMore: (ShowEpisode) -> Unit = {},
    onPlay: (EpisodeEntity) -> Unit = {},
    /** The episode playing now, for its pause button; null while nothing plays. */
    nowPlaying: EpisodeRef? = null,
    /** The speed of shows that have none of their own, which this show's settings start from. */
    generalSpeed: Double = 1.0,
    /** Saves the show's own settings. */
    onSettings: (ShowSettings) -> Unit = {},
    /** The library's folders, by name, for moving the show into one. */
    folders: List<String> = emptyList(),
    /** Moves the show to a folder, or out of the one it is in (null). */
    onMoveToFolder: (String?) -> Unit = {},
    onNewFolder: () -> Unit = {},
    snackbarHostState: SnackbarHostState = remember { SnackbarHostState() },
) {
    var menuOpen by remember { mutableStateOf(false) }
    var confirmUnfollow by rememberSaveable { mutableStateOf(false) }
    var choosing by rememberSaveable { mutableStateOf(false) }
    var moving by rememberSaveable { mutableStateOf(false) }
    val podcast = state?.podcast
    val search = rememberPullDownSearchState()
    val terms = search.terms
    val episodes = state?.episodes.orEmpty()
    val listState = rememberSearchedListState(terms)
    val shown = remember(episodes, terms) { episodes.filter { terms.matches(it.episode.title) } }
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        snackbarHost = { SnackbarHost(snackbarHostState) },
        topBar = {
            TopAppBar(
                title = {},
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
                actions = {
                    if (podcast != null) {
                        PullDownSearchButton(search, stringResource(R.string.show_search))
                        IconButton(onClick = { menuOpen = true }) {
                            Icon(Icons.Filled.MoreVert, contentDescription = stringResource(R.string.more))
                        }
                        DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                            DropdownMenuItem(text = { Text(stringResource(R.string.show_settings)) }, onClick = {
                                menuOpen = false
                                choosing = true
                            })
                            DropdownMenuItem(text = { Text(stringResource(R.string.move_to_folder)) }, onClick = {
                                menuOpen = false
                                moving = true
                            })
                            DropdownMenuItem(text = { Text(stringResource(R.string.unfollow)) }, onClick = {
                                menuOpen = false
                                confirmUnfollow = true
                            })
                        }
                    }
                },
            )
        },
    ) { padding ->
        if (podcast == null) return@Scaffold
        PullDownSearch(search, stringResource(R.string.show_search), Modifier.padding(padding).fillMaxSize()) {
            if (shown.isEmpty() && !terms.isEmpty) {
                NoMatches(search.text)
                return@PullDownSearch
            }
            LazyColumn(Modifier.fillMaxSize(), state = listState) {
                if (terms.isEmpty) item(key = "header") { ShowHeader(podcast) }
                item(key = "title") {
                    Text(
                        if (terms.isEmpty) {
                            stringResource(R.string.episodes)
                        } else {
                            pluralStringResource(R.plurals.episode_count, shown.size, shown.size)
                        },
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.padding(start = 16.dp, top = 8.dp, bottom = 4.dp),
                    )
                }
                items(shown, key = { it.episode.guid }) { item ->
                    val (episode, episodeState) = item
                    EpisodeListItem(
                        title = episode.title ?: episode.guid,
                        supporting = Formatting.date(episode.publishedAt),
                        state = episodeState,
                        durationSec = episode.durationSec,
                        imageUrl = episode.imageUrl ?: podcast.imageUrl,
                        onClick = { onEpisode(episode) },
                        onPlay = { onPlay(episode) },
                        playing = nowPlaying == EpisodeRef(episode.podcastId, episode.guid),
                        onMore = { onEpisodeMore(item) },
                    )
                    HorizontalDivider(Modifier.padding(start = 76.dp))
                }
            }
        }
    }
    if (choosing && podcast != null) {
        ShowSettingsDialog(
            settings = ShowSettings(podcast),
            generalSpeed = generalSpeed,
            onSave = {
                choosing = false
                onSettings(it)
            },
            onDismiss = { choosing = false },
        )
    }
    if (moving && podcast != null) {
        MoveToFolderDialog(
            folders = folders,
            current = podcast.folder,
            onPick = {
                moving = false
                onMoveToFolder(it)
            },
            onNew = {
                moving = false
                onNewFolder()
            },
            onDismiss = { moving = false },
        )
    }
    if (confirmUnfollow && podcast != null) {
        AlertDialog(
            onDismissRequest = { confirmUnfollow = false },
            text = { Text(stringResource(R.string.unfollow_confirm, podcast.title ?: podcast.feedUrl)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmUnfollow = false
                    onUnfollow()
                }) { Text(stringResource(R.string.unfollow)) }
            },
            dismissButton = {
                TextButton(
                    onClick = { confirmUnfollow = false },
                ) { Text(stringResource(R.string.cancel)) }
            },
        )
    }
}

@Composable
private fun ShowHeader(podcast: PodcastEntity) {
    Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            Artwork(podcast.imageUrl, size = 120.dp)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    podcast.title ?: podcast.feedUrl,
                    style = MaterialTheme.typography.headlineSmall,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
                podcast.author?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }
        podcast.description?.let {
            // Show notes are HTML; rendered as styled text, links included.
            Text(
                AnnotatedString.fromHtml(it),
                style = MaterialTheme.typography.bodyMedium,
                maxLines = 4,
                overflow = TextOverflow.Ellipsis,
            )
        }
        podcast.refreshError?.let {
            Text(
                stringResource(R.string.refresh_failed, it),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.error,
            )
        }
    }
}
