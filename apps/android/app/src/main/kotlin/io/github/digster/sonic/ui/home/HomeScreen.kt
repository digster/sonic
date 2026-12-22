package io.github.digster.sonic.ui.home

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.tooling.preview.Preview
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.components.EpisodeRowItem
import io.github.digster.sonic.ui.components.Formatting
import io.github.digster.sonic.ui.components.SonicIcons
import io.github.digster.sonic.ui.sync.DriveAttentionCard
import io.github.digster.sonic.ui.theme.SonicTheme
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn

data class HomeUiState(
    val hasShows: Boolean,
    /** Episodes started and not finished: a flat list, the quickest way back in. */
    val continueListening: List<EpisodeRow>,
    /** "New from your shows": the last [LibraryRepository.RECENT_DAYS] days, one group per show. */
    val newByShow: List<ShowGroup>,
)

class HomeViewModel(
    library: LibraryRepository,
) : ViewModel() {
    val state: StateFlow<HomeUiState?> =
        combine(
            library.observePodcasts(),
            library.observeInProgress(),
            library.observeRecent(),
        ) { podcasts, inProgress, recent ->
            HomeUiState(
                hasShows = podcasts.isNotEmpty(),
                continueListening = inProgress,
                newByShow = groupByShow(recent),
            )
        }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)
}

/**
 * Home: "Continue listening" and "New from your shows" in one place. A tap on
 * an episode opens it ([onEpisode]); its round button plays it ([onPlay]). Until a
 * show is followed it shows how to add one.
 *
 * "New from your shows" lists one row per show; a tap opens or closes its
 * episodes ([onToggleShow]). Which shows are open ([expandedShows], by show id)
 * is kept by the caller, above this tab, so switching tabs does not close them.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HomeScreen(
    state: HomeUiState?,
    onEpisode: (EpisodeRow) -> Unit,
    modifier: Modifier = Modifier,
    expandedShows: Set<String> = emptySet(),
    onToggleShow: (podcastId: String) -> Unit = {},
    onOpenShow: (podcastId: String) -> Unit = {},
    onPlay: (EpisodeRow) -> Unit = {},
    /** The episode playing now, for its pause button; null while nothing plays. */
    nowPlaying: EpisodeRef? = null,
    onEpisodeMore: (EpisodeRow) -> Unit = {},
    onOpenSettings: () -> Unit = {},
    onOpenHistory: () -> Unit = {},
    refreshing: Boolean = false,
    onRefresh: () -> Unit = {},
    backgroundStep: BackgroundStep? = null,
    onBackgroundStep: () -> Unit = {},
    onDismissBackgroundStep: () -> Unit = {},
    /** What Drive sync needs from the owner, if anything (ui/sync's driveAttention). */
    driveAttention: String? = null,
    snackbarHostState: SnackbarHostState = remember { SnackbarHostState() },
) {
    Scaffold(
        modifier = modifier.fillMaxSize(),
        contentWindowInsets = WindowInsets(0),
        snackbarHost = { SnackbarHost(snackbarHostState) },
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.home_title)) },
                actions = {
                    IconButton(onClick = onOpenHistory) {
                        Icon(SonicIcons.History, contentDescription = stringResource(R.string.history_title))
                    }
                    IconButton(onClick = onOpenSettings) {
                        Icon(Icons.Filled.Settings, contentDescription = stringResource(R.string.settings))
                    }
                },
            )
        },
    ) { padding ->
        when {
            state == null -> {
                // still loading: show nothing rather than a flash of the empty state
            }

            !state.hasShows -> {
                EmptyHome(Modifier.padding(padding))
            }

            else -> {
                // An open group's rows sit on a faint tint, so they read as the show's.
                val groupTint = Modifier.background(MaterialTheme.colorScheme.surfaceContainerLow)
                // Pull down to check every show for new episodes now.
                PullToRefreshBox(refreshing, onRefresh, Modifier.padding(padding).fillMaxSize()) {
                    LazyColumn(Modifier.fillMaxSize()) {
                        if (driveAttention != null) {
                            item(key = "drive") { DriveAttentionCard(driveAttention, onOpenSettings) }
                        }
                        if (backgroundStep != null) {
                            item(key = "background") {
                                BackgroundCard(backgroundStep, onBackgroundStep, onDismissBackgroundStep)
                            }
                        }
                        if (state.continueListening.isNotEmpty()) {
                            item { SectionTitle(stringResource(R.string.continue_listening)) }
                            items(
                                state.continueListening,
                                key = { "c-${it.podcastId}-${it.guid}" },
                            ) { row ->
                                EpisodeRowItem(
                                    row,
                                    nowPlaying == EpisodeRef(row.podcastId, row.guid),
                                    onEpisode,
                                    onPlay,
                                    onEpisodeMore,
                                )
                            }
                        }
                        item(key = "new") { SectionTitle(stringResource(R.string.new_from_your_shows)) }
                        if (state.newByShow.isEmpty()) {
                            item(key = "nothing-new") { NothingNew() }
                        }
                        state.newByShow.forEach { group ->
                            val expanded = group.podcastId in expandedShows
                            item(key = "show-${group.podcastId}") {
                                ShowGroupHeader(
                                    group,
                                    expanded,
                                    onToggle = { onToggleShow(group.podcastId) },
                                    modifier = Modifier.animateItem(),
                                )
                            }
                            if (expanded) {
                                items(
                                    group.episodes.take(SHOW_GROUP_EPISODE_LIMIT),
                                    key = { "n-${it.podcastId}-${it.guid}" },
                                ) { row ->
                                    EpisodeRowItem(
                                        row,
                                        nowPlaying == EpisodeRef(row.podcastId, row.guid),
                                        onEpisode,
                                        onPlay,
                                        onEpisodeMore,
                                        modifier = Modifier.animateItem().then(groupTint),
                                        // The show's name is in the heading; the date says more here.
                                        supporting = Formatting.date(row.publishedAt),
                                    )
                                }
                                item(key = "all-${group.podcastId}") {
                                    AllEpisodesRow(
                                        onClick = { onOpenShow(group.podcastId) },
                                        modifier = Modifier.animateItem().then(groupTint),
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

/** The steps of the background setup card, in the order they are asked. */
enum class BackgroundStep { ALLOW_BACKGROUND, SAMSUNG_NEVER_SLEEPING }

/** Asks, without blocking anything, for what keeps background checks on time. */
@Composable
private fun BackgroundCard(
    step: BackgroundStep,
    onAct: () -> Unit,
    onDismiss: () -> Unit,
) {
    OutlinedCard(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(stringResource(R.string.background_card_title), style = MaterialTheme.typography.titleMedium)
            Text(
                stringResource(
                    when (step) {
                        BackgroundStep.ALLOW_BACKGROUND -> R.string.background_card_allow_body
                        BackgroundStep.SAMSUNG_NEVER_SLEEPING -> R.string.background_card_samsung_body
                    },
                ),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End)) {
                TextButton(onClick = onDismiss) { Text(stringResource(R.string.not_now)) }
                FilledTonalButton(onClick = onAct) {
                    Text(
                        stringResource(
                            when (step) {
                                BackgroundStep.ALLOW_BACKGROUND -> R.string.background_card_allow
                                BackgroundStep.SAMSUNG_NEVER_SLEEPING -> R.string.background_card_open_list
                            },
                        ),
                    )
                }
            }
        }
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.titleMedium,
        modifier = Modifier.padding(start = 16.dp, top = 16.dp, bottom = 4.dp),
    )
}

/** Under "New from your shows" when no followed show has published in Home's window. */
@Composable
private fun NothingNew() {
    val days = LibraryRepository.RECENT_DAYS.toInt()
    Text(
        pluralStringResource(R.plurals.home_nothing_new, days, days),
        style = MaterialTheme.typography.bodyMedium,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
    )
}

@Composable
private fun EmptyHome(modifier: Modifier = Modifier) {
    Column(
        modifier = modifier.fillMaxSize().padding(horizontal = 32.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(text = stringResource(R.string.home_empty_title), style = MaterialTheme.typography.titleLarge)
        Text(
            text = stringResource(R.string.home_empty_body),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
    }
}

@Preview(showBackground = true)
@Composable
private fun HomeScreenPreview() {
    SonicTheme(dynamicColor = false) { HomeScreen(HomeUiState(false, emptyList(), emptyList()), onEpisode = {}) }
}
