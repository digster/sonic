package io.github.digster.sonic.ui.bookmarks

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.BookmarkRow
import io.github.digster.sonic.core.model.BookmarkSummary
import io.github.digster.sonic.core.model.BookmarkedEpisodes
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.components.Artwork
import io.github.digster.sonic.ui.components.SonicIcons

/** What a list of bookmarks can ask for. */
interface BookmarkActions {
    /** Plays the episode from a bookmark's moment. */
    fun play(
        ref: EpisodeRef,
        positionSec: Long,
    )

    /** Opens the bookmark's note, to change it or to remove the bookmark. */
    fun edit(bookmark: BookmarkDraft)
}

/**
 * What the bookmark dialog is open for: a new bookmark ([id] is null) or one that
 * is there. It holds the episode and the moment, not "what is playing now", which
 * may move on while the note is written.
 */
data class BookmarkDraft(
    val ref: EpisodeRef,
    val positionSec: Long,
    val id: String? = null,
    val note: String? = null,
) {
    companion object {
        /** Keeps the dialog open, and what it is for, when the phone is turned. */
        val Saver: Saver<BookmarkDraft?, Any> =
            listSaver(
                save = { draft ->
                    draft?.run { listOf(ref.podcastId, ref.guid, positionSec, id, note) }.orEmpty()
                },
                restore = {
                    if (it.isEmpty()) {
                        null
                    } else {
                        BookmarkDraft(
                            EpisodeRef(it[0] as String, it[1] as String),
                            it[2] as Long,
                            it[3] as String?,
                            it[4] as String?,
                        )
                    }
                },
            )
    }
}

/** The bookmark as the shared rules (their order, the Markdown) take it. */
fun BookmarkRow.summary() =
    BookmarkSummary(id, EpisodeRef(podcastId, guid), positionSec, note, madeAt, title, podcastTitle, publishedAt)

/** Asks for a bookmark's note, which may stay empty. One that is there already can be removed. */
@Composable
fun BookmarkDialog(
    draft: BookmarkDraft,
    onSave: (note: String) -> Unit,
    onRemove: () -> Unit,
    onDismiss: () -> Unit,
) {
    var text by rememberSaveable { mutableStateOf(draft.note.orEmpty()) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.bookmark_at, BookmarkedEpisodes.moment(draft.positionSec))) },
        text = {
            OutlinedTextField(
                value = text,
                onValueChange = { text = it },
                label = { Text(stringResource(R.string.bookmark_note)) },
                minLines = 2,
                maxLines = 8,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                modifier = Modifier.fillMaxWidth(),
            )
        },
        confirmButton = { TextButton(onClick = { onSave(text) }) { Text(stringResource(R.string.save)) } },
        dismissButton = {
            if (draft.id != null) {
                TextButton(onClick = onRemove) {
                    Text(stringResource(R.string.bookmark_remove), color = MaterialTheme.colorScheme.error)
                }
            }
            TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) }
        },
    )
}

/** A bookmark in a list: its moment and its note. A tap plays from there; the pencil changes it. */
@Composable
fun BookmarkItem(
    ref: EpisodeRef,
    id: String,
    positionSec: Long,
    note: String?,
    actions: BookmarkActions,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier.fillMaxWidth().clickable { actions.play(ref, positionSec) },
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            BookmarkedEpisodes.moment(positionSec),
            style = MaterialTheme.typography.labelLarge,
            color = MaterialTheme.colorScheme.primary,
            modifier = Modifier.widthIn(min = 56.dp),
        )
        Text(
            note ?: stringResource(R.string.bookmark_no_note),
            style = MaterialTheme.typography.bodyMedium,
            color =
                if (note == null) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface,
            maxLines = 6,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f).padding(vertical = 12.dp),
        )
        IconButton(onClick = { actions.edit(BookmarkDraft(ref, positionSec, id, note)) }) {
            Icon(
                Icons.Filled.Edit,
                contentDescription = stringResource(R.string.bookmark_edit),
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(20.dp),
            )
        }
    }
}

/**
 * Every bookmark, by episode, the one bookmarked last first. A tap on the
 * episode opens its page. The bar's button writes them all to a Markdown file.
 * [bookmarks] is null while loading.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BookmarksScreen(
    bookmarks: List<BookmarkRow>?,
    actions: BookmarkActions,
    onBack: () -> Unit,
    onOpenEpisode: (EpisodeRef) -> Unit,
    onExport: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val episodes = remember(bookmarks) { BookmarkedEpisodes.of(bookmarks.orEmpty().map(BookmarkRow::summary)) }
    val artwork =
        remember(bookmarks) { bookmarks.orEmpty().associate { EpisodeRef(it.podcastId, it.guid) to it.imageUrl } }
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.bookmarks)) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
                actions = {
                    if (episodes.isNotEmpty()) {
                        TextButton(onClick = onExport) { Text(stringResource(R.string.bookmarks_export)) }
                    }
                },
            )
        },
    ) { padding ->
        if (bookmarks == null) return@Scaffold
        if (episodes.isEmpty()) {
            Box(Modifier.padding(padding).fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                Text(
                    stringResource(R.string.bookmarks_empty),
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
            }
            return@Scaffold
        }
        LazyColumn(Modifier.padding(padding).fillMaxSize()) {
            episodes.forEach { group ->
                val key = "${group.episode.podcastId}/${group.episode.guid}"
                val details = group.bookmarks.first()
                item(key = key) {
                    EpisodeHeading(details, artwork[group.episode]) { onOpenEpisode(group.episode) }
                }
                items(group.bookmarks, key = { it.id }) {
                    BookmarkItem(
                        group.episode,
                        it.id,
                        it.positionSec,
                        it.note,
                        actions,
                        Modifier.padding(start = 16.dp, end = 4.dp),
                    )
                }
                item(key = "$key/end") { HorizontalDivider(Modifier.padding(top = 4.dp)) }
            }
        }
    }
}

/** The episode over its bookmarks. */
@Composable
private fun EpisodeHeading(
    details: BookmarkSummary,
    imageUrl: String?,
    onClick: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Artwork(imageUrl, size = 40.dp)
        Column(Modifier.weight(1f)) {
            Text(
                details.title ?: details.episode.guid,
                style = MaterialTheme.typography.titleSmall,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            details.showTitle?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** The way to the bookmarks from Library's Saved tab: a row above the saved episodes. */
@Composable
fun BookmarksRow(
    count: Int,
    onClick: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 16.dp, vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(Modifier.size(48.dp), contentAlignment = Alignment.Center) {
            Icon(SonicIcons.Flag, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
        }
        Column {
            Text(stringResource(R.string.bookmarks), style = MaterialTheme.typography.titleSmall)
            Text(
                pluralStringResource(R.plurals.bookmark_count, count, count),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}
