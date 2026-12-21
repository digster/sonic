package io.github.digster.sonic.ui.search

import android.content.Intent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.fromHtml
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.FeedPreview
import io.github.digster.sonic.core.data.PreviewEpisode
import io.github.digster.sonic.core.data.PreviewResult
import io.github.digster.sonic.search.FollowedShows
import io.github.digster.sonic.search.ShowSearch
import io.github.digster.sonic.ui.components.Artwork
import io.github.digster.sonic.ui.components.Formatting
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/** What a preview starts from: the feed, and what the directory said about the show (shown while it loads). */
data class PreviewRequest(
    val feedUrl: String,
    val title: String? = null,
    val author: String? = null,
    val artworkUrl: String? = null,
    val genre: String? = null,
)

/** A preview's state: the feed as read (null while it loads), and whether the show is followed. */
data class PreviewUiState(
    val result: PreviewResult? = null,
    /** The show's id when it is in the library. */
    val followedId: String? = null,
    val following: Boolean = false,
)

/**
 * Reads a show's feed for its preview, and follows it on request. The show counts
 * as followed by the feed's own id once read, else by the address it was found at.
 */
class ShowPreviewViewModel(
    private val request: PreviewRequest,
    private val preview: suspend (String) -> PreviewResult,
    private val search: ShowSearch,
) : ViewModel() {
    private val result = MutableStateFlow<PreviewResult?>(null)

    val state: StateFlow<PreviewUiState> =
        combine(result, search.followed, search.following) { read, followed, following ->
            PreviewUiState(read, followedId(read, followed), request.feedUrl in following)
        }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), PreviewUiState())

    init {
        load()
    }

    private fun followedId(
        read: PreviewResult?,
        followed: FollowedShows,
    ): String? {
        val id = ((read as? PreviewResult.Preview)?.preview)?.podcastId
        return id?.takeIf(followed::contains) ?: followed.podcastId(request.feedUrl)
    }

    /** Reads the feed (again, after a failure). */
    fun load() {
        result.value = null
        viewModelScope.launch { result.value = preview(request.feedUrl) }
    }

    fun follow() = search.follow(request.feedUrl)
}

/** A show that is not followed yet, read from its feed: its description and every episode, with Follow. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ShowPreviewScreen(
    request: PreviewRequest,
    state: PreviewUiState,
    onBack: () -> Unit,
    onFollow: () -> Unit,
    onOpenShow: (String) -> Unit,
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val preview = (state.result as? PreviewResult.Preview)?.preview
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = {},
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(Modifier.padding(padding).fillMaxSize()) {
            item { PreviewHeader(request, preview, state, onFollow, onOpenShow) }
            when (val result = state.result) {
                null -> {
                    item {
                        Box(Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                            val loading = stringResource(R.string.preview_loading)
                            CircularProgressIndicator(Modifier.semantics { contentDescription = loading })
                        }
                    }
                }

                is PreviewResult.Failed -> {
                    item {
                        Column(
                            Modifier.fillMaxWidth().padding(32.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(stringResource(R.string.preview_failed), style = MaterialTheme.typography.titleMedium)
                            Text(
                                result.reason,
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                textAlign = TextAlign.Center,
                            )
                            Button(onClick = onRetry) { Text(stringResource(R.string.search_try_again)) }
                        }
                    }
                }

                is PreviewResult.Preview -> {
                    item {
                        Text(
                            pluralStringResource(
                                R.plurals.preview_episodes,
                                result.preview.episodes.size,
                                result.preview.episodes.size,
                            ),
                            style = MaterialTheme.typography.titleMedium,
                            modifier = Modifier.padding(start = 16.dp, top = 16.dp, bottom = 4.dp),
                        )
                    }
                    items(result.preview.episodes, key = { it.key }) { episode ->
                        PreviewEpisodeRow(episode)
                        HorizontalDivider(Modifier.padding(start = 16.dp))
                    }
                }
            }
        }
    }
}

@Composable
private fun PreviewHeader(
    request: PreviewRequest,
    preview: FeedPreview?,
    state: PreviewUiState,
    onFollow: () -> Unit,
    onOpenShow: (String) -> Unit,
) {
    val context = LocalContext.current
    var expanded by rememberSaveable { mutableStateOf(false) }
    val title = preview?.title ?: request.title
    Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            Artwork(preview?.imageUrl ?: request.artworkUrl, size = 120.dp)
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    title ?: request.feedUrl,
                    style = MaterialTheme.typography.headlineSmall,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
                listOfNotNull(preview?.author ?: request.author, request.genre)
                    .joinToString(" · ")
                    .ifEmpty { null }
                    ?.let {
                        Text(
                            it,
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            FollowButton(state.followedId != null, state.following, onFollow, prominent = true)
            state.followedId?.let { id ->
                OutlinedButton(onClick = { onOpenShow(id) }) { Text(stringResource(R.string.search_open_show)) }
            }
            // Only web links are offered, as in show notes.
            preview?.link?.takeIf { it.startsWith("https://") || it.startsWith("http://") }?.let { link ->
                TextButton(onClick = { context.startActivity(Intent(Intent.ACTION_VIEW, link.toUri())) }) {
                    Text(stringResource(R.string.search_website))
                }
            }
        }
        preview?.summary?.let {
            // Show notes are HTML; rendered as styled text, links included.
            Text(
                AnnotatedString.fromHtml(it),
                style = MaterialTheme.typography.bodyMedium,
                maxLines = if (expanded) Int.MAX_VALUE else 4,
                overflow = TextOverflow.Ellipsis,
            )
            // A link-styled line, not a TextButton: a button's minimum width would indent the word.
            Text(
                stringResource(if (expanded) R.string.show_less else R.string.show_more),
                style = MaterialTheme.typography.labelLarge,
                color = MaterialTheme.colorScheme.primary,
                modifier =
                    Modifier
                        .clickable(role = Role.Button) { expanded = !expanded }
                        .padding(vertical = 8.dp),
            )
        }
    }
}

/** One episode of a previewed show: its title, date and length. */
@Composable
private fun PreviewEpisodeRow(episode: PreviewEpisode) {
    Column(
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Text(
            episode.title ?: episode.key,
            style = MaterialTheme.typography.bodyLarge,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
        listOfNotNull(Formatting.date(episode.publishedAt), Formatting.duration(episode.durationSec))
            .joinToString(" · ")
            .ifEmpty { null }
            ?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
    }
}
