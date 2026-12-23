package io.github.digster.sonic.ui.show

import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.FeedPreview
import io.github.digster.sonic.core.data.PreviewResult
import io.github.digster.sonic.core.directory.DirectoryShow
import io.github.digster.sonic.core.feed.Recommendation
import io.github.digster.sonic.search.FollowedShows
import io.github.digster.sonic.ui.search.DirectoryShowRow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/**
 * Names the shows another one recommends: feeds give little but their addresses, so
 * the top of each show's own feed is read once its row comes into sight.
 */
class RecommendedViewModel(
    private val read: suspend (feedUrl: String) -> PreviewResult,
) : ViewModel() {
    private val _known = MutableStateFlow<Map<String, DirectoryShow>>(emptyMap())
    val known: StateFlow<Map<String, DirectoryShow>> = _known.asStateFlow()
    private val asked = mutableSetOf<String>()

    fun name(show: Recommendation) {
        if (!asked.add(show.feedUrl)) return
        viewModelScope.launch {
            val preview = (read(show.feedUrl) as? PreviewResult.Preview)?.preview ?: return@launch
            _known.update { it + (show.feedUrl to preview.listing(show)) }
        }
    }
}

private fun FeedPreview.listing(show: Recommendation) =
    show.listing().copy(title = title ?: show.title, author = author, artworkUrl = imageUrl)

/** The show as a list of found shows has it, with what the recommendation itself says. */
private fun Recommendation.listing() = DirectoryShow(id = 0, feedUrl = feedUrl, title = title)

/** The shows that a show recommends, each with Follow; a tap opens one. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RecommendedScreen(
    shows: List<Recommendation>,
    known: Map<String, DirectoryShow>,
    followed: FollowedShows,
    following: Set<String>,
    onName: (Recommendation) -> Unit,
    onOpen: (DirectoryShow) -> Unit,
    onFollow: (feedUrl: String) -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.recommended_title)) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
            )
        },
    ) { padding ->
        LazyColumn(Modifier.padding(padding).fillMaxSize()) {
            items(shows, key = { it.feedUrl }) { show ->
                LaunchedEffect(show.feedUrl) { onName(show) }
                val listing = known[show.feedUrl] ?: show.listing()
                DirectoryShowRow(
                    listing,
                    followed = followed.podcastId(show.feedUrl) != null,
                    following = show.feedUrl in following,
                    onOpen = { onOpen(listing) },
                    onFollow = { onFollow(show.feedUrl) },
                )
            }
        }
    }
}
