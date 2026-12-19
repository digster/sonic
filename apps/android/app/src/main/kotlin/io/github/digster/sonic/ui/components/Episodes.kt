package io.github.digster.sonic.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.MoreVert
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
 * An episode in a list: title, show or date, length, and its state marker.
 *
 * [onMore] adds a "more" button (and the same on a long press) that opens the
 * episode's actions; [trailing] adds something after the marker, such as Up
 * Next's drag handle. [note] is a line of its own under the details, such as
 * where a download stands, in [noteColor] (the error colour for a failure).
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
    onMore: (() -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null,
    note: String? = null,
    noteColor: Color = Color.Unspecified,
) {
    Row(
        modifier =
            modifier
                .fillMaxWidth()
                .combinedClickable(onClick = onClick, onLongClick = onMore)
                .padding(start = 16.dp, end = if (onMore != null || trailing != null) 4.dp else 16.dp)
                .padding(vertical = 12.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Artwork(imageUrl, size = 48.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, style = MaterialTheme.typography.titleSmall, maxLines = 2, overflow = TextOverflow.Ellipsis)
            val details =
                listOfNotNull(
                    supporting,
                    if (state is EpisodeState.InProgress) {
                        Formatting.remaining(
                            state.positionSec,
                            durationSec,
                        )
                    } else {
                        Formatting.duration(durationSec)
                    },
                ).joinToString(" · ")
            if (details.isNotEmpty()) {
                Text(
                    details,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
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
            if (state is EpisodeState.InProgress) {
                LinearProgressIndicator(
                    progress = { state.fraction },
                    modifier = Modifier.width(120.dp).padding(top = 4.dp),
                )
            }
        }
        StateMarker(state)
        if (onMore != null) {
            IconButton(onClick = onMore) {
                Icon(Icons.Filled.MoreVert, contentDescription = stringResource(R.string.episode_actions))
            }
        }
        trailing?.invoke()
    }
}

/** A dot for unplayed, nothing extra for in progress (its bar shows), a tick for played. */
@Composable
fun StateMarker(state: EpisodeState) {
    val description =
        when (state) {
            EpisodeState.Unplayed -> "Unplayed"
            is EpisodeState.InProgress -> "In progress"
            EpisodeState.Played -> "Played"
        }
    Box(Modifier.size(24.dp).semantics { contentDescription = description }, contentAlignment = Alignment.Center) {
        when (state) {
            EpisodeState.Unplayed -> {
                Box(
                    Modifier.size(8.dp).clip(CircleShape).background(MaterialTheme.colorScheme.primary),
                )
            }

            EpisodeState.Played -> {
                Icon(
                    Icons.Filled.Check,
                    contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            is EpisodeState.InProgress -> {
                // its progress bar shows the state
            }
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
                model = url,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.matchParentSize(),
            )
        }
    }
}
