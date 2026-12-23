package io.github.digster.sonic.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.takeOrElse
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.model.SecureAddress
import io.github.digster.sonic.ui.theme.LocalCompactLists

/** Where an episode stands, shown wherever it is listed (plan: "Progress is always visible"). */
sealed interface EpisodeState {
    data object Unplayed : EpisodeState

    data class InProgress(
        val positionSec: Long,
        val durationSec: Long?,
    ) : EpisodeState {
        val fraction: Float get() =
            durationSec?.takeIf { it > 0 }?.let { (positionSec.toFloat() / it).coerceIn(0f, 1f) }
                ?: 0f
    }

    data object Played : EpisodeState

    companion object {
        fun of(
            positionSec: Long?,
            durationSec: Long?,
            played: Boolean?,
        ): EpisodeState =
            when {
                played == true -> Played
                positionSec != null && positionSec > 0 -> InProgress(positionSec, durationSec)
                else -> Unplayed
            }
    }
}

/**
 * An episode in a list, as the plan's mockups draw it: title, then its state
 * inline with the details (a dot for unplayed, a bar for in progress, a tick
 * for played), and a round play button.
 *
 * [onClick] is a tap on the row (most lists open the episode). [onPlay] adds
 * the round play button, showing pause while [playing]. [onMore] adds a "more"
 * button (and the same on a long press) that opens the episode's actions;
 * [trailing] adds something after it, such as Up Next's drag handle. [note] is
 * a line of its own under the details, such as where a download stands, in
 * [noteColor] (the error colour for a failure).
 */
@Composable
fun EpisodeListItem(
    title: String,
    supporting: String?,
    state: EpisodeState,
    durationSec: Long?,
    imageUrl: String?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    onPlay: (() -> Unit)? = null,
    playing: Boolean = false,
    onMore: (() -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null,
    note: String? = null,
    noteColor: Color = Color.Unspecified,
) {
    val hasTrailing = onPlay != null || onMore != null || trailing != null
    val compact = LocalCompactLists.current
    Row(
        modifier =
            modifier
                .fillMaxWidth()
                .combinedClickable(onClick = onClick, onLongClick = onMore)
                .padding(start = 16.dp, end = if (hasTrailing) 4.dp else 16.dp)
                .padding(vertical = if (compact) 4.dp else 12.dp)
                // Low, and still as high as a finger needs.
                .heightIn(min = 48.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Artwork(imageUrl, size = if (compact) 36.dp else 48.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(if (compact) 0.dp else 2.dp)) {
            Text(
                title,
                style = MaterialTheme.typography.titleSmall,
                maxLines = if (compact) 1 else 2,
                overflow = TextOverflow.Ellipsis,
            )
            val length =
                when (state) {
                    is EpisodeState.InProgress -> Formatting.remaining(state.positionSec, durationSec)
                    EpisodeState.Played -> stringResource(R.string.played)
                    EpisodeState.Unplayed -> Formatting.duration(durationSec)
                }
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                StateMarker(state)
                Text(
                    listOfNotNull(supporting, length).joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (note != null) {
                Text(
                    note,
                    style = MaterialTheme.typography.bodySmall,
                    color = noteColor.takeOrElse { MaterialTheme.colorScheme.onSurfaceVariant },
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (onPlay != null) {
            FilledTonalIconButton(onClick = onPlay, modifier = Modifier.size(40.dp)) {
                Icon(
                    if (playing) SonicIcons.Pause else Icons.Filled.PlayArrow,
                    contentDescription = stringResource(if (playing) R.string.pause else R.string.play),
                )
            }
        }
        if (onMore != null) {
            IconButton(onClick = onMore) {
                Icon(Icons.Filled.MoreVert, contentDescription = stringResource(R.string.episode_actions))
            }
        }
        trailing?.invoke()
    }
}

/**
 * An episode from a cross-show list (Home, Saved): its show beside its state,
 * a tap opens it, and the round button plays it (or pauses it, while [playing]).
 * Under a show's own heading (Home's groups) [supporting] gives the date instead.
 */
@Composable
fun EpisodeRowItem(
    row: EpisodeRow,
    playing: Boolean,
    onOpen: (EpisodeRow) -> Unit,
    onPlay: (EpisodeRow) -> Unit,
    onMore: (EpisodeRow) -> Unit,
    modifier: Modifier = Modifier,
    supporting: String? = row.podcastTitle,
) {
    EpisodeListItem(
        modifier = modifier,
        title = row.title ?: row.guid,
        supporting = supporting,
        state = EpisodeState.of(row.positionSec, row.durationSec, row.played),
        durationSec = row.durationSec,
        imageUrl = row.imageUrl ?: row.podcastImageUrl,
        onClick = { onOpen(row) },
        onPlay = { onPlay(row) },
        playing = playing,
        onMore = { onMore(row) },
    )
}

/**
 * Where an episode stands, inline before its length: a dot for unplayed, a
 * short bar for in progress, a tick for played (plan, "Progress is always visible").
 */
@Composable
fun StateMarker(state: EpisodeState) {
    val description =
        when (state) {
            EpisodeState.Unplayed -> "Unplayed"
            is EpisodeState.InProgress -> "In progress"
            EpisodeState.Played -> "Played"
        }
    val marked = Modifier.semantics { contentDescription = description }
    when (state) {
        EpisodeState.Unplayed -> {
            Box(marked.size(6.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primary))
        }

        is EpisodeState.InProgress -> {
            LinearProgressIndicator(progress = { state.fraction }, modifier = marked.width(28.dp))
        }

        EpisodeState.Played -> {
            Icon(
                Icons.Filled.Check,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = marked.size(14.dp),
            )
        }
    }
}

/**
 * Show or episode artwork, square with soft corners, on a neutral tile until it
 * loads. Pass [size] for a fixed size, or a [modifier] that sizes it (a grid cell).
 */
@Composable
fun Artwork(
    url: String?,
    modifier: Modifier = Modifier,
    size: Dp? = null,
) {
    val shape = RoundedCornerShape(if (size != null) size / 8 else 12.dp)
    val sized = if (size != null) modifier.size(size) else modifier.aspectRatio(1f)
    Box(sized.clip(shape).background(MaterialTheme.colorScheme.surfaceContainerHigh)) {
        if (url != null) {
            AsyncImage(
                model = SecureAddress.of(url),
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.matchParentSize(),
            )
        }
    }
}
