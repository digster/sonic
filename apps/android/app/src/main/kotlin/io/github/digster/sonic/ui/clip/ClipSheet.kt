package io.github.digster.sonic.ui.clip

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.RangeSlider
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.material3.rememberRangeSliderState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.model.BookmarkedEpisodes
import io.github.digster.sonic.core.model.Clip
import io.github.digster.sonic.ui.components.SonicIcons
import kotlin.math.roundToLong

/** What the clip sheet can ask for. */
interface ClipActions {
    fun startAt(sec: Long)

    fun endAt(sec: Long)

    fun listen()

    fun share()
}

/** Chooses a stretch of the episode, and shares it as an audio file. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ClipSheet(
    draft: ClipDraft,
    clip: Clip,
    isMaking: Boolean,
    isListening: Boolean,
    hasFailed: Boolean,
    actions: ClipActions,
    onDismiss: () -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded)),
    ) {
        ClipChooser(draft, clip, isMaking, isListening, hasFailed, actions)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ClipChooser(
    draft: ClipDraft,
    clip: Clip,
    isMaking: Boolean,
    isListening: Boolean,
    hasFailed: Boolean,
    actions: ClipActions,
    modifier: Modifier = Modifier,
) {
    val colors = MaterialTheme.colorScheme
    Column(
        modifier
            .fillMaxWidth()
            .verticalScroll(
                rememberScrollState(),
            ).padding(horizontal = 24.dp)
            .padding(bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column {
            Text(stringResource(R.string.clip_title), style = MaterialTheme.typography.titleMedium)
            draft.title?.let {
                Text(
                    it,
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Text(
            pluralStringResource(
                R.plurals.clip_range,
                clip.lengthSec.toInt(),
                BookmarkedEpisodes.moment(clip.startSec),
                BookmarkedEpisodes.moment(clip.endSec),
                clip.lengthSec.toInt(),
            ),
            style = MaterialTheme.typography.titleLarge,
        )
        val reach = draft.reach
        val rangeLabel = stringResource(R.string.clip_slider)
        val slider =
            rememberRangeSliderState(
                clip.startSec.toFloat(),
                clip.endSec.toFloat(),
                0,
                reach.first.toFloat()..reach.last.toFloat(),
            )
        // The thumbs are where the clip is, also when one took the other along. A start is
        // never let past the end, so it makes way first.
        LaunchedEffect(clip) {
            slider.startValue = reach.first.toFloat()
            slider.endValue = clip.endSec.toFloat()
            slider.startValue = clip.startSec.toFloat()
        }
        RangeSlider(
            state = slider,
            onValueChange = { range ->
                // One thumb moves at a time; the rules may take the other along.
                val (start, end) = range.start.roundToLong() to range.endInclusive.roundToLong()
                if (start != clip.startSec) {
                    actions.startAt(start)
                } else if (end != clip.endSec) {
                    actions.endAt(end)
                }
            },
            modifier = Modifier.semantics { contentDescription = rangeLabel },
        )
        // To the second, which a thumb on a slider is not.
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Edge(stringResource(R.string.clip_start), clip.startSec, actions::startAt)
            Edge(stringResource(R.string.clip_end), clip.endSec, actions::endAt)
        }
        if (hasFailed) {
            Text(
                stringResource(R.string.clip_failed),
                style = MaterialTheme.typography.bodyMedium,
                color = colors.error,
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            OutlinedButton(onClick = actions::listen, enabled = !isMaking, modifier = Modifier.weight(1f)) {
                Icon(
                    if (isListening) SonicIcons.Pause else Icons.Filled.PlayArrow,
                    contentDescription = null,
                    modifier = Modifier.padding(end = 8.dp).size(18.dp),
                )
                Text(stringResource(if (isListening) R.string.clip_stop else R.string.clip_listen))
            }
            Button(onClick = actions::share, enabled = !isMaking, modifier = Modifier.weight(1f)) {
                if (isMaking) {
                    CircularProgressIndicator(
                        Modifier.padding(end = 8.dp).size(18.dp),
                        color = LocalContentColor.current,
                        strokeWidth = 2.dp,
                    )
                } else {
                    Icon(
                        Icons.Filled.Share,
                        contentDescription = null,
                        modifier = Modifier.padding(end = 8.dp).size(18.dp),
                    )
                }
                Text(stringResource(if (isMaking) R.string.clip_making else R.string.share))
            }
        }
        Text(
            stringResource(R.string.clip_note),
            style = MaterialTheme.typography.bodySmall,
            color = colors.onSurfaceVariant,
        )
    }
}

/** "Start 12:04", with a second less or more. */
@Composable
private fun Edge(
    label: String,
    sec: Long,
    onMove: (Long) -> Unit,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = { onMove(sec - 1) }) {
            Icon(SonicIcons.Remove, contentDescription = stringResource(R.string.clip_earlier, label))
        }
        Column(horizontalAlignment = Alignment.CenterHorizontally) {
            Text(
                label,
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text(BookmarkedEpisodes.moment(sec), style = MaterialTheme.typography.labelLarge)
        }
        IconButton(onClick = { onMove(sec + 1) }) {
            Icon(Icons.Filled.Add, contentDescription = stringResource(R.string.clip_later, label))
        }
    }
}
