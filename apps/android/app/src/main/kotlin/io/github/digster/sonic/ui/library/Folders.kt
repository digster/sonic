package io.github.digster.sonic.ui.library

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Clear
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.model.SearchTerms
import io.github.digster.sonic.core.model.ShowFolder
import io.github.digster.sonic.ui.components.Artwork
import io.github.digster.sonic.ui.components.NoMatches
import io.github.digster.sonic.ui.components.PullDownSearch
import io.github.digster.sonic.ui.components.PullDownSearchButton
import io.github.digster.sonic.ui.components.rememberPullDownSearchState
import io.github.digster.sonic.ui.components.rememberSearchedListState
import java.text.Collator

/** A folder and the shows that carry its name, in the library's order. */
data class FolderOfShows(
    val name: String,
    val shows: List<PodcastEntity>,
)

/** A place in the Shows tab: a folder, or a show that is in none. */
sealed interface ShelfItem {
    /** Tells it from every other; a folder can be called what a show's id is. */
    val key: String

    data class Folder(
        val folder: FolderOfShows,
    ) : ShelfItem {
        override val key get() = "folder|${folder.name}"
    }

    data class Show(
        val show: PodcastEntity,
    ) : ShelfItem {
        override val key get() = "show|${show.id}"
    }
}

/**
 * Shows put in their folders: the folders by name, and the shows that are in none. The
 * Shows tab lists them one among the other (`LibraryListing.shelved`).
 */
data class ShelvedShows(
    val folders: List<FolderOfShows>,
    val loose: List<PodcastEntity>,
) {
    companion object {
        fun of(podcasts: List<PodcastEntity>): ShelvedShows {
            val byName = Collator.getInstance()
            return ShelvedShows(
                folders =
                    podcasts
                        .filter { it.folder != null }
                        .groupBy { it.folder!! }
                        .map { (name, shows) -> FolderOfShows(name, shows) }
                        .sortedWith { a, b -> byName.compare(a.name, b.name) },
                loose = podcasts.filter { it.folder == null },
            )
        }

        /**
         * What a search finds: folders by their name, and every show that matches,
         * in a folder or not, so a show is found wherever it was put.
         */
        fun matching(
            podcasts: List<PodcastEntity>,
            terms: SearchTerms,
        ): ShelvedShows =
            of(podcasts).copy(
                folders = of(podcasts).folders.filter { terms.matches(it.name) },
                loose = podcasts.filter { terms.matches(it.title ?: it.feedUrl, it.author) },
            )
    }
}

/** A folder in the grid: the artwork of its first four shows, its name and how many it holds. */
@Composable
internal fun FolderTile(
    folder: FolderOfShows,
    onClick: () -> Unit,
) {
    val count = folder.shows.size
    Column(Modifier.clickable(onClick = onClick), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Column(
            Modifier
                .fillMaxWidth()
                .aspectRatio(1f)
                .clip(RoundedCornerShape(12.dp))
                .background(MaterialTheme.colorScheme.secondaryContainer)
                .padding(8.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            repeat(2) { row ->
                Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    repeat(2) { column ->
                        val show = folder.shows.getOrNull(row * 2 + column)
                        val cell = Modifier.weight(1f).clip(RoundedCornerShape(6.dp))
                        // An empty corner keeps its place, so one show does not fill the tile.
                        if (show != null) Artwork(show.imageUrl, cell) else Column(cell.aspectRatio(1f)) {}
                    }
                }
            }
        }
        Column {
            Text(
                folder.name,
                style = MaterialTheme.typography.labelLarge,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                pluralStringResource(R.plurals.show_count, count, count),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

/**
 * A folder's page: its shows, and in the menu its editor and its end. Once its
 * last show is gone (moved here, or by another device) there is no such folder,
 * and the page closes. [shows] is null while loading.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FolderScreen(
    name: String,
    shows: List<PodcastEntity>?,
    onBack: () -> Unit,
    onOpenShow: (String) -> Unit,
    onEdit: () -> Unit,
    onRemove: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var menuOpen by remember { mutableStateOf(false) }
    var confirmRemove by rememberSaveable { mutableStateOf(false) }
    val leave by rememberUpdatedState(onBack)
    val gone = shows != null && shows.isEmpty()
    LaunchedEffect(gone) { if (gone) leave() }
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = { Text(name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
                actions = {
                    IconButton(onClick = { menuOpen = true }) {
                        Icon(Icons.Filled.MoreVert, contentDescription = stringResource(R.string.more))
                    }
                    DropdownMenu(expanded = menuOpen, onDismissRequest = { menuOpen = false }) {
                        DropdownMenuItem(text = { Text(stringResource(R.string.edit_folder)) }, onClick = {
                            menuOpen = false
                            onEdit()
                        })
                        DropdownMenuItem(text = { Text(stringResource(R.string.remove_folder)) }, onClick = {
                            menuOpen = false
                            confirmRemove = true
                        })
                    }
                },
            )
        },
    ) { padding ->
        LazyVerticalGrid(
            columns = GridCells.Adaptive(minSize = 104.dp),
            contentPadding = PaddingValues(16.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
            modifier = Modifier.padding(padding).fillMaxSize(),
        ) {
            items(shows.orEmpty(), key = { it.id }) { show -> ShowTile(show, onClick = { onOpenShow(show.id) }) }
        }
    }
    if (confirmRemove) {
        AlertDialog(
            onDismissRequest = { confirmRemove = false },
            title = { Text(stringResource(R.string.remove_folder_title, name)) },
            text = { Text(stringResource(R.string.remove_folder_body)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmRemove = false
                    onRemove()
                }) { Text(stringResource(R.string.remove_folder)) }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemove = false }) { Text(stringResource(R.string.cancel)) }
            },
        )
    }
}

/** Keeps the ticks when the phone is turned: a Bundle holds a list, not a set. */
private val TicksSaver =
    Saver<MutableState<Set<String>>, ArrayList<String>>(
        save = { ArrayList(it.value) },
        restore = { mutableStateOf(it.toSet()) },
    )

/**
 * Makes a folder, or changes one ([original]): its name, and which shows are in
 * it. Both at once, since a folder is only a name on its shows and an empty one
 * is none. [adding] is a show to start a new folder with. A show that is in
 * another folder says so, as ticking it moves it.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FolderEditorScreen(
    original: String?,
    podcasts: List<PodcastEntity>?,
    onClose: () -> Unit,
    onSave: (name: String, members: Set<String>) -> Unit,
    modifier: Modifier = Modifier,
    adding: String? = null,
) {
    Scaffold(modifier = modifier, contentWindowInsets = WindowInsets(0)) { padding ->
        // The ticks start from the library, so nothing shows until it has been read.
        if (podcasts == null) return@Scaffold
        var name by rememberSaveable { mutableStateOf(original.orEmpty()) }
        var ticked by rememberSaveable(saver = TicksSaver) {
            mutableStateOf(
                podcasts
                    .filter { (original != null && it.folder == original) || it.id == adding }
                    .map { it.id }
                    .toSet(),
            )
        }
        val ready = ShowFolder.clean(name) != null && ticked.isNotEmpty()
        val search = rememberPullDownSearchState()
        val terms = search.terms
        val listState = rememberSearchedListState(terms)
        val shown = remember(podcasts, terms) { podcasts.filter { terms.matches(it.title ?: it.feedUrl, it.author) } }
        Column(Modifier.padding(padding).fillMaxSize()) {
            TopAppBar(
                title = {
                    Text(stringResource(if (original == null) R.string.new_folder else R.string.edit_folder))
                },
                navigationIcon = {
                    IconButton(onClick = onClose) {
                        Icon(Icons.Filled.Clear, contentDescription = stringResource(R.string.cancel))
                    }
                },
                actions = {
                    PullDownSearchButton(search, stringResource(R.string.folder_search))
                    TextButton(onClick = { onSave(name, ticked) }, enabled = ready) {
                        Text(stringResource(R.string.save))
                    }
                },
            )
            OutlinedTextField(
                value = name,
                onValueChange = { name = it },
                label = { Text(stringResource(R.string.folder_name)) },
                singleLine = true,
                keyboardOptions =
                    KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
                modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
            )
            PullDownSearch(search, stringResource(R.string.folder_search), Modifier.weight(1f).fillMaxWidth()) {
                if (shown.isEmpty()) {
                    NoMatches(search.text)
                    return@PullDownSearch
                }
                LazyColumn(Modifier.fillMaxSize(), state = listState) {
                    items(shown, key = { it.id }) { show ->
                        ShowTick(
                            show,
                            elsewhere = show.folder?.takeIf { it != original },
                            ticked = show.id in ticked,
                            onTick = { on -> ticked = if (on) ticked + show.id else ticked - show.id },
                        )
                    }
                }
            }
        }
    }
}

/** A show in the editor's list; the whole row ticks it. */
@Composable
private fun ShowTick(
    show: PodcastEntity,
    elsewhere: String?,
    ticked: Boolean,
    onTick: (Boolean) -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .toggleable(value = ticked, role = Role.Checkbox, onValueChange = onTick)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Artwork(show.imageUrl, size = 40.dp)
        Column(Modifier.weight(1f)) {
            Text(
                show.title ?: show.feedUrl,
                style = MaterialTheme.typography.bodyLarge,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (elsewhere != null) {
                Text(
                    stringResource(R.string.in_folder, elsewhere),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Checkbox(checked = ticked, onCheckedChange = null)
    }
}

/** Picks the folder a show goes into: none, one of [folders], or a new one. */
@Composable
fun MoveToFolderDialog(
    folders: List<String>,
    current: String?,
    onPick: (String?) -> Unit,
    onNew: () -> Unit,
    onDismiss: () -> Unit,
) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.move_to_folder)) },
        text = {
            LazyColumn(Modifier.heightIn(max = 360.dp)) {
                item {
                    Row(
                        Modifier.fillMaxWidth().clickable(onClick = onNew).padding(vertical = 12.dp),
                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Icon(Icons.Filled.Add, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
                        Text(
                            stringResource(R.string.new_folder),
                            style = MaterialTheme.typography.bodyLarge,
                            color = MaterialTheme.colorScheme.primary,
                        )
                    }
                }
                items(listOf<String?>(null) + folders, key = { it ?: "" }) { folder ->
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .selectable(
                                selected = folder == current,
                                role = Role.RadioButton,
                                onClick = { onPick(folder) },
                            ).padding(vertical = 10.dp),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        RadioButton(selected = folder == current, onClick = null)
                        Text(
                            folder ?: stringResource(R.string.no_folder),
                            style = MaterialTheme.typography.bodyLarge,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
}
