package io.github.digster.sonic.ui.search

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.directory.DirectoryShow
import io.github.digster.sonic.core.directory.SearchOutcome
import io.github.digster.sonic.ui.components.Artwork
import io.github.digster.sonic.ui.components.SonicIcons

/** What the Search tab can ask of the app. */
interface SearchActions {
    fun query(text: String)

    /** The keyboard's search key. */
    fun submit()

    fun retry()

    fun follow(feedUrl: String)

    /** A result tapped: its page if it is followed, else its preview. */
    fun open(show: DirectoryShow)

    /** A pasted feed address, previewed before following. */
    fun preview(feedUrl: String)

    fun openShow(podcastId: String)
}

/**
 * The Search tab: a field for a show's name or a pasted link, then what it found
 * (shows from the directory, each with Follow), a feed address to follow, or why
 * the text leads nowhere.
 */
@Composable
fun SearchScreen(
    text: String,
    state: SearchUiState,
    actions: SearchActions,
    modifier: Modifier = Modifier,
) {
    Column(modifier.fillMaxSize()) {
        SearchField(text, actions)
        Box(Modifier.height(2.dp).fillMaxWidth()) {
            if (state.refreshing) LinearProgressIndicator(Modifier.fillMaxWidth())
        }
        when (val phase = state.phase) {
            SearchPhase.Idle -> {
                Message(stringResource(R.string.search_hint_title), stringResource(R.string.search_hint_body))
            }

            SearchPhase.Searching -> {
                val searching = stringResource(R.string.search_searching)
                // Read out by TalkBack, which has nothing else to say while the first answer loads.
                Centered { CircularProgressIndicator(Modifier.semantics { contentDescription = searching }) }
            }

            is SearchPhase.Failed -> {
                Message(stringResource(R.string.search_failed_title), phase.message) {
                    Button(onClick = actions::retry) { Text(stringResource(R.string.search_try_again)) }
                }
            }

            is SearchPhase.Found -> {
                Found(phase.outcome, state, actions)
            }
        }
    }
}

@Composable
private fun SearchField(
    text: String,
    actions: SearchActions,
) {
    TextField(
        value = text,
        onValueChange = actions::query,
        placeholder = { Text(stringResource(R.string.search_field)) },
        leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
        trailingIcon = {
            if (text.isNotEmpty()) {
                IconButton(onClick = { actions.query("") }) {
                    Icon(Icons.Filled.Clear, contentDescription = stringResource(R.string.search_clear))
                }
            }
        },
        singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { actions.submit() }),
        shape = CircleShape,
        colors =
            TextFieldDefaults.colors(
                focusedIndicatorColor = Color.Transparent,
                unfocusedIndicatorColor = Color.Transparent,
                disabledIndicatorColor = Color.Transparent,
            ),
        modifier =
            Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 12.dp),
    )
}

@Composable
private fun Found(
    outcome: SearchOutcome,
    state: SearchUiState,
    actions: SearchActions,
) {
    when (outcome) {
        SearchOutcome.Nothing -> {
            Message(stringResource(R.string.search_hint_title), stringResource(R.string.search_hint_body))
        }

        is SearchOutcome.Unusable -> {
            Message(stringResource(R.string.search_unusable_title), outcome.reason)
        }

        is SearchOutcome.Feed -> {
            FeedAddressResult(outcome.url, state, actions)
        }

        is SearchOutcome.Shows -> {
            if (outcome.shows.isEmpty()) {
                when (val origin = outcome.origin) {
                    is SearchOutcome.Origin.Spotify -> {
                        Message(
                            stringResource(R.string.search_spotify_missing, origin.name.title),
                            stringResource(R.string.search_spotify_missing_body),
                        )
                    }

                    is SearchOutcome.Origin.Search -> {
                        Message(
                            stringResource(R.string.search_no_results, origin.terms),
                            stringResource(R.string.search_no_results_body),
                        )
                    }

                    SearchOutcome.Origin.AppleLink -> {
                        Message(stringResource(R.string.search_hint_title), stringResource(R.string.search_hint_body))
                    }
                }
            } else {
                Results(outcome, state, actions)
            }
        }
    }
}

@Composable
private fun Results(
    outcome: SearchOutcome.Shows,
    state: SearchUiState,
    actions: SearchActions,
) {
    val note =
        when (val origin = outcome.origin) {
            is SearchOutcome.Origin.Search -> {
                null
            }

            SearchOutcome.Origin.AppleLink -> {
                stringResource(R.string.search_apple_note)
            }

            is SearchOutcome.Origin.Spotify -> {
                origin.name.publisher?.let {
                    stringResource(
                        R.string.search_spotify_note_publisher,
                        origin.name.title,
                        it,
                    )
                }
                    ?: stringResource(R.string.search_spotify_note, origin.name.title)
            }
        }
    LazyColumn(Modifier.fillMaxSize()) {
        if (note != null) {
            item {
                Text(
                    note,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                )
            }
        }
        items(outcome.shows, key = { it.id }) { show ->
            DirectoryShowRow(
                show,
                followed = state.followed.podcastId(show.feedUrl) != null,
                following = show.feedUrl in state.following,
                onOpen = { actions.open(show) },
                onFollow = { actions.follow(show.feedUrl) },
            )
            HorizontalDivider(Modifier.padding(start = 84.dp))
        }
    }
}

/** One show from the directory: artwork, name, author, details, and Follow. */
@Composable
fun DirectoryShowRow(
    show: DirectoryShow,
    followed: Boolean,
    following: Boolean,
    onOpen: () -> Unit,
    onFollow: () -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(onClick = onOpen)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Artwork(show.artworkUrl, size = 52.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                show.title ?: show.feedUrl,
                style = MaterialTheme.typography.titleMedium,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            show.author?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            details(show)?.let {
                Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        FollowButton(followed, following, onFollow)
    }
}

/** "History · 42 episodes". */
@Composable
private fun details(show: DirectoryShow): String? {
    val count =
        show.episodeCount?.let {
            pluralStringResource(R.plurals.preview_episodes, it.coerceAtMost(Int.MAX_VALUE.toLong()).toInt(), it)
        }
    return listOfNotNull(show.genre, count).joinToString(" · ").ifEmpty { null }
}

/** Follow, a spinner while following, or Following once the show is in the library. */
@Composable
fun FollowButton(
    followed: Boolean,
    following: Boolean,
    onFollow: () -> Unit,
    prominent: Boolean = false,
) {
    when {
        followed -> {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Icon(Icons.Filled.Check, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(stringResource(R.string.search_following), color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }

        following -> {
            CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.dp)
        }

        prominent -> {
            Button(onClick = onFollow) { Text(stringResource(R.string.follow)) }
        }

        else -> {
            OutlinedButton(onClick = onFollow) { Text(stringResource(R.string.follow)) }
        }
    }
}

/** A pasted feed address: follow it as it is, or look at it first. */
@Composable
private fun FeedAddressResult(
    url: String,
    state: SearchUiState,
    actions: SearchActions,
) {
    val podcastId = state.followed.podcastId(url)
    Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(
                SonicIcons.Feed,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
                modifier = Modifier.size(32.dp),
            )
            Column {
                Text(stringResource(R.string.search_feed_address), style = MaterialTheme.typography.titleMedium)
                Text(
                    url,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.MiddleEllipsis,
                )
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (podcastId != null) {
                OutlinedButton(
                    onClick = { actions.openShow(podcastId) },
                ) { Text(stringResource(R.string.search_open_show)) }
            } else {
                OutlinedButton(onClick = { actions.preview(url) }) { Text(stringResource(R.string.search_preview)) }
            }
            FollowButton(
                podcastId != null,
                url in state.following,
                onFollow = { actions.follow(url) },
                prominent = true,
            )
        }
    }
}

@Composable
private fun Centered(content: @Composable () -> Unit) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { content() }
}

/** A title and a line or two, centred, with an optional action under them. */
@Composable
private fun Message(
    title: String,
    body: String,
    action: (@Composable () -> Unit)? = null,
) {
    Column(
        Modifier.fillMaxSize().padding(32.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(title, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
        Text(
            body,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center,
        )
        action?.invoke()
    }
}
