package io.github.digster.sonic.ui.transcript

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.transcripts.TranscriptParagraph
import io.github.digster.sonic.core.data.transcripts.TranscriptResult
import io.github.digster.sonic.core.model.BookmarkedEpisodes
import io.github.digster.sonic.ui.components.NoMatches
import io.github.digster.sonic.ui.components.PullDownSearch
import io.github.digster.sonic.ui.components.PullDownSearchButton
import io.github.digster.sonic.ui.components.rememberPullDownSearchState
import io.github.digster.sonic.ui.components.rememberSearchedListState
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

/** An episode's transcript as it is asked for; null while it is on its way. */
class TranscriptViewModel(
    private val get: suspend () -> TranscriptResult,
) : ViewModel() {
    private val _result = MutableStateFlow<TranscriptResult?>(null)
    val result: StateFlow<TranscriptResult?> = _result.asStateFlow()

    init {
        load()
    }

    fun load() {
        _result.value = null
        viewModelScope.launch { _result.value = get() }
    }
}

/**
 * An episode's transcript. A tap on a paragraph plays from there. While the
 * episode plays, the paragraph being said ([current]) is marked and kept in sight,
 * until the list is moved by hand; a button goes back to it. Pulling down searches,
 * and lists the paragraphs that match.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun TranscriptScreen(
    title: String,
    result: TranscriptResult?,
    /** The paragraph being said; null when the episode is not the one in the player. */
    current: Int?,
    onBack: () -> Unit,
    onPlayFrom: (startMs: Long) -> Unit,
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
    /** A paragraph that search found: the page opens there, with it marked. */
    found: Int? = null,
) {
    val search = rememberPullDownSearchState()
    val terms = search.terms
    val listState = rememberSearchedListState(terms)
    // Moving the list by hand stops it from following; it starts by following, unless it was opened at a place.
    var follows by rememberSaveable { mutableStateOf(found == null) }
    var isAtFound by rememberSaveable { mutableStateOf(found == null) }
    val dragged by listState.interactionSource.collectIsDraggedAsState()
    LaunchedEffect(dragged) { if (dragged) follows = false }
    if (terms.isEmpty) Follow(listState, current.takeIf { follows })
    // Once: a turned phone keeps the place it was scrolled to.
    val isRead = result is TranscriptResult.Found
    LaunchedEffect(isRead) {
        if (!isRead || isAtFound || found == null) return@LaunchedEffect
        val height = snapshotFlow { listState.layoutInfo.viewportSize.height }.first { it > 0 }
        listState.scrollToItem(found, -height / 3)
        isAtFound = true
    }
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = {
                    Column {
                        Text(stringResource(R.string.transcript))
                        Text(
                            title,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
                actions = {
                    if (result is TranscriptResult.Found) {
                        PullDownSearchButton(search, stringResource(R.string.transcript_search))
                    }
                },
            )
        },
        floatingActionButton = {
            if (!follows && current != null && terms.isEmpty) {
                ExtendedFloatingActionButton(onClick = { follows = true }) {
                    Text(stringResource(R.string.transcript_follow))
                }
            }
        },
    ) { padding ->
        when (result) {
            null -> {
                Box(Modifier.padding(padding).fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
            }

            TranscriptResult.None -> {
                Message(stringResource(R.string.transcript_none), Modifier.padding(padding))
            }

            is TranscriptResult.Failed -> {
                Message(stringResource(R.string.transcript_failed, result.reason), Modifier.padding(padding), onRetry)
            }

            is TranscriptResult.Found -> {
                val shown =
                    remember(result, terms) {
                        result.paragraphs.withIndex().filter { (_, it) -> terms.matches(it.text, it.speaker) }
                    }
                PullDownSearch(
                    search,
                    stringResource(R.string.transcript_search),
                    Modifier.padding(padding).fillMaxSize(),
                ) {
                    if (shown.isEmpty()) {
                        NoMatches(search.text)
                        return@PullDownSearch
                    }
                    Column(Modifier.fillMaxSize()) {
                        if (result.isMade) {
                            Text(
                                stringResource(R.string.transcript_made),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                            )
                        }
                        // Room under the last paragraph for the button over it.
                        LazyColumn(Modifier.weight(1f), listState, contentPadding = PaddingValues(bottom = 88.dp)) {
                            itemsIndexed(shown, key = { _, it -> it.index }) { place, (index, paragraph) ->
                                Paragraph(
                                    paragraph,
                                    // Who speaks is said when it changes, and over the first of what a search found.
                                    namesSpeaker = place == 0 || shown[place - 1].value.speaker != paragraph.speaker,
                                    isCurrent = index == current,
                                    isFound = index == found,
                                    onPlayFrom,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/** Keeps the paragraph at [index] in sight, a third of the way down; does nothing for null. */
@Composable
private fun Follow(
    state: LazyListState,
    index: Int?,
) {
    // The first time it goes straight there: a long way to scroll otherwise.
    var isThere by remember { mutableStateOf(false) }
    LaunchedEffect(index) {
        if (index == null) return@LaunchedEffect
        val third = state.layoutInfo.viewportSize.height / 3
        if (isThere) state.animateScrollToItem(index, -third) else state.scrollToItem(index, -third)
        isThere = true
    }
}

@Composable
private fun Paragraph(
    paragraph: TranscriptParagraph,
    namesSpeaker: Boolean,
    isCurrent: Boolean,
    isFound: Boolean,
    onPlayFrom: (Long) -> Unit,
) {
    val start = paragraph.startMs
    Column(
        Modifier
            .fillMaxWidth()
            .then(if (start != null) Modifier.clickable { onPlayFrom(start) } else Modifier)
            .then(
                when {
                    isCurrent -> Modifier.background(MaterialTheme.colorScheme.secondaryContainer)
                    isFound -> Modifier.background(MaterialTheme.colorScheme.tertiaryContainer)
                    else -> Modifier
                },
            ).semantics { selected = isCurrent }
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        val label =
            listOfNotNull(
                start?.let { BookmarkedEpisodes.moment(it / 1000) },
                paragraph.speaker?.takeIf { namesSpeaker },
            )
        if (label.isNotEmpty()) {
            Text(
                label.joinToString(" · "),
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.primary,
            )
        }
        Text(paragraph.text, style = MaterialTheme.typography.bodyLarge)
    }
}

@Composable
private fun Message(
    text: String,
    modifier: Modifier = Modifier,
    onRetry: (() -> Unit)? = null,
) {
    Column(
        modifier.fillMaxSize().padding(32.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            text,
            style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
        if (onRetry != null) TextButton(onClick = onRetry) { Text(stringResource(R.string.search_try_again)) }
    }
}
