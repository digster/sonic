package io.github.digster.sonic.ui.home

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.ui.components.Artwork
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.components.Formatting

/**
 * One followed show's recent episodes, as Home lists them under "New from your
 * shows": a single row for the show that opens to show its episodes.
 */
data class ShowGroup(
    val podcastId: String,
    val title: String?,
    val imageUrl: String?,
    /** The show's episodes from Home's window, newest first. Never empty. */
    val episodes: List<EpisodeRow>,
) {
    /** Episodes not started yet; ones in progress or played are not counted. */
    val unplayed: Int
        get() = episodes.count { EpisodeState.of(it.positionSec, it.durationSec, it.played) == EpisodeState.Unplayed }

    /** When the newest episode came out, if its feed dates it. */
    val latestAt: Long? get() = episodes.first().publishedAt
}

/**
 * At most this many episodes show in an open group. A daily show has about 30
 * in Home's window; the group's "All episodes" row leads to the rest.
 */
const val SHOW_GROUP_EPISODE_LIMIT = 10

/**
 * Recent episodes, newest first (as `LibraryRepository.observeRecent` gives
 * them), as one group per show. Groups come in the order of each show's newest
 * episode, and keep their episodes in the order given: `groupBy` keeps both
 * the first-seen order of its keys and the order within each key.
 */
fun groupByShow(rows: List<EpisodeRow>): List<ShowGroup> =
    rows.groupBy { it.podcastId }.map { (podcastId, episodes) ->
        val first = episodes.first()
        ShowGroup(podcastId, first.podcastTitle, first.podcastImageUrl, episodes)
    }

/**
 * A show's row in "New from your shows": artwork, name, how many episodes are
 * unplayed and when the newest came out, and a chevron at the end that turns
 * when the group opens. The whole row is one button; screen readers hear
 * "Expanded" or "Collapsed" with it.
 */
@Composable
internal fun ShowGroupHeader(
    group: ShowGroup,
    expanded: Boolean,
    onToggle: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val chevronTurn by animateFloatAsState(if (expanded) 180f else 0f, label = "chevron")
    val state = stringResource(if (expanded) R.string.show_group_expanded else R.string.show_group_collapsed)
    val count =
        if (group.unplayed > 0) {
            pluralStringResource(R.plurals.show_group_unplayed, group.unplayed, group.unplayed)
        } else {
            pluralStringResource(R.plurals.episode_count, group.episodes.size, group.episodes.size)
        }
    Row(
        modifier =
            modifier
                .fillMaxWidth()
                .clickable(
                    onClickLabel =
                        stringResource(
                            if (expanded) R.string.show_group_close else R.string.show_group_open,
                        ),
                    role = Role.Button,
                    onClick = onToggle,
                ).semantics { stateDescription = state }
                .padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Artwork(group.imageUrl, size = 48.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                group.title ?: group.episodes.first().guid,
                style = MaterialTheme.typography.titleMedium,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                listOfNotNull(count, Formatting.date(group.latestAt)).joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
            )
        }
        Icon(
            Icons.Filled.KeyboardArrowDown,
            contentDescription = null, // the row's state description says it
            tint = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.rotate(chevronTurn),
        )
    }
}

/** The last row of an open group: opens the show's page, which lists every episode. */
@Composable
internal fun AllEpisodesRow(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Row(
        modifier =
            modifier
                .fillMaxWidth()
                .clickable(role = Role.Button, onClick = onClick)
                // Lines up with the episode titles: row padding + artwork + gap.
                .padding(start = 76.dp, end = 16.dp, top = 12.dp, bottom = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            stringResource(R.string.show_group_all_episodes),
            style = MaterialTheme.typography.labelLarge,
            color = MaterialTheme.colorScheme.primary,
        )
        Icon(
            Icons.AutoMirrored.Filled.KeyboardArrowRight,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.primary,
            modifier = Modifier.size(18.dp),
        )
    }
}
