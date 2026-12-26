package io.github.digster.sonic.ui.library

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MenuDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.LastHeard
import io.github.digster.sonic.core.data.db.PlaylistSummary
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.LibraryOrder
import io.github.digster.sonic.core.model.LibrarySort
import io.github.digster.sonic.core.model.LibrarySortKey
import io.github.digster.sonic.core.model.ListeningStretch
import io.github.digster.sonic.ui.components.SonicIcons
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onStart

/**
 * How Library lists shows and playlists: the order that was chosen, when each of them was
 * last heard, which "Recents" goes by, and when each show was last updated, by its id,
 * which "Recently updated" does.
 */
data class LibraryListing(
    val sort: LibrarySort = LibrarySort(),
    val lastHeard: LastHeard = LastHeard(),
    val lastUpdated: Map<String, Long> = emptyMap(),
) {
    fun shows(podcasts: List<PodcastEntity>): List<PodcastEntity> = sort.sorted(podcasts, ::key)

    /** Not by [PodcastEntity.changedAt]: that is of what syncs, and moving a show to a folder changes it. */
    private fun key(show: PodcastEntity) =
        LibrarySortKey(
            id = show.id,
            name = show.title ?: show.feedUrl,
            addedAt = show.subscribedAt,
            usedAt = lastHeard.shows[show.id],
            updatedAt = lastUpdated[show.id],
        )

    /** Changing a playlist is using it too, and is what updates it. */
    fun playlists(playlists: List<PlaylistSummary>): List<PlaylistSummary> =
        sort.sorted(playlists) {
            LibrarySortKey(
                id = it.id,
                name = it.name,
                addedAt = it.createdAt,
                usedAt = maxOf(it.changedAt, lastHeard.playlists[it.id] ?: it.changedAt),
                updatedAt = it.changedAt,
            )
        }

    /**
     * The folders and the shows in none, one among the other in this order, as are the shows in
     * every folder. A folder has no dates of its own: its shows' latest count.
     */
    fun shelved(shelved: ShelvedShows): List<ShelfItem> {
        val folders = shelved.folders.map { ShelfItem.Folder(it.copy(shows = shows(it.shows))) }
        return sort.sorted(folders + shelved.loose.map(ShelfItem::Show)) { item ->
            when (item) {
                is ShelfItem.Show -> {
                    key(item.show)
                }

                is ShelfItem.Folder -> {
                    LibrarySortKey(
                        id = item.folder.name,
                        name = item.folder.name,
                        addedAt = item.folder.shows.maxOfOrNull { it.subscribedAt },
                        usedAt =
                            item.folder.shows
                                .mapNotNull { lastHeard.shows[it.id] }
                                .maxOrNull(),
                        updatedAt =
                            item.folder.shows
                                .mapNotNull { lastUpdated[it.id] }
                                .maxOrNull(),
                    )
                }
            }
        }
    }
}

/**
 * How Library is sorted, as the settings and the library change. Only the order that goes by
 * them asks for [lastUpdated]: every new episode has them looked up anew. Until they are
 * there the listing before stays, so no list is shown in an order it does not keep.
 */
@OptIn(ExperimentalCoroutinesApi::class)
fun libraryListings(
    sort: Flow<LibrarySort>,
    lastHeard: Flow<LastHeard>,
    lastUpdated: Flow<Map<String, Long>>,
): Flow<LibraryListing> {
    val sorted =
        sort.flatMapLatest { chosen ->
            val updates = if (chosen.order == LibraryOrder.UPDATED) lastUpdated else flowOf(emptyMap())
            updates.map { chosen to it }
        }
    return combine(sorted, lastHeard) { (chosen, updates), heard -> LibraryListing(chosen, heard, updates) }
}

/**
 * The episode that began to play last, and when, out of what plays now ([playing], null
 * while nothing does). It stays when it is paused: its show would drop from the top of
 * the recents until the history has the stretch. Null first, so that nobody has to wait.
 */
fun lastStarted(
    playing: Flow<EpisodeRef?>,
    now: () -> Long,
): Flow<ListeningStretch?> =
    playing
        .distinctUntilChanged()
        .filterNotNull()
        .map<EpisodeRef, ListeningStretch?> { ListeningStretch(it, now(), listenedSec = 0, completed = false) }
        .onStart { emit(null) }

/**
 * Says how the list below it is sorted; a tap opens the orders. It is the list's first
 * row and scrolls away with it, as Spotify's does.
 */
@Composable
internal fun SortRow(
    sort: LibrarySort,
    onSort: (LibrarySort) -> Unit,
    modifier: Modifier = Modifier,
) {
    var open by remember { mutableStateOf(false) }
    Box(modifier) {
        Row(
            Modifier
                .clip(RoundedCornerShape(8.dp))
                .clickable(onClickLabel = stringResource(R.string.sort_by), role = Role.Button) { open = true }
                .heightIn(min = 36.dp)
                .padding(end = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Direction(sort, Modifier.size(18.dp))
            Text(stringResource(sort.order.label), style = MaterialTheme.typography.labelLarge)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            Text(
                stringResource(R.string.sort_by),
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
            )
            for (order in LibraryOrder.entries) {
                val chosen = order == sort.order
                val accent = MaterialTheme.colorScheme.primary
                DropdownMenuItem(
                    text = { Text(stringResource(order.label)) },
                    // The one that is chosen turns round.
                    onClick = {
                        open = false
                        onSort(sort.choosing(order))
                    },
                    modifier = Modifier.semantics { selected = chosen },
                    trailingIcon = if (chosen) ({ Direction(sort) }) else null,
                    colors =
                        if (chosen) {
                            MenuDefaults.itemColors(textColor = accent, trailingIconColor = accent)
                        } else {
                            MenuDefaults.itemColors()
                        },
                )
            }
        }
    }
}

/** An arrow for the way round, which TalkBack reads out. */
@Composable
private fun Direction(
    sort: LibrarySort,
    modifier: Modifier = Modifier,
) {
    val label =
        when (sort.order) {
            LibraryOrder.ALPHABETICAL -> {
                if (sort.ascending) R.string.sort_a_to_z else R.string.sort_z_to_a
            }

            LibraryOrder.RECENTS, LibraryOrder.ADDED, LibraryOrder.UPDATED -> {
                if (sort.ascending) R.string.sort_oldest_first else R.string.sort_latest_first
            }
        }
    Icon(
        if (sort.ascending) SonicIcons.ArrowUp else SonicIcons.ArrowDown,
        contentDescription = stringResource(label),
        modifier = modifier,
    )
}

private val LibraryOrder.label: Int
    get() =
        when (this) {
            LibraryOrder.RECENTS -> R.string.sort_recents
            LibraryOrder.ADDED -> R.string.sort_added
            LibraryOrder.UPDATED -> R.string.sort_updated
            LibraryOrder.ALPHABETICAL -> R.string.sort_alphabetical
        }
