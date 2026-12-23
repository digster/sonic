package io.github.digster.sonic.ui.components

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.model.EpisodeFilter

/** Chips on one line, which scrolls sideways when they do not fit. */
@Composable
fun ChipRow(
    modifier: Modifier = Modifier,
    content: @Composable RowScope.() -> Unit,
) {
    Row(
        modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
        content = content,
    )
}

/** Keeps a filter when the phone is turned. */
val EpisodeFilterSaver: Saver<EpisodeFilter, Any> =
    listSaver(
        save = { listOf(it.listened?.name, it.downloaded, it.saved, it.length?.name) },
        restore = {
            EpisodeFilter(
                (it[0] as String?)?.let(EpisodeFilter.Listened::valueOf),
                it[1] as Boolean,
                it[2] as Boolean,
                (it[3] as String?)?.let(EpisodeFilter.Length::valueOf),
            )
        },
    )

/**
 * Narrows a list of episodes. A chip that is on is turned off by another tap; how
 * far an episode has been heard is one of three, and so is its length.
 */
@Composable
fun EpisodeFilterChips(
    filter: EpisodeFilter,
    onChange: (EpisodeFilter) -> Unit,
    modifier: Modifier = Modifier,
) {
    ChipRow(modifier) {
        EpisodeFilter.Listened.entries.forEach { choice ->
            val isOn = filter.listened == choice
            Chip(choice.label, isOn) { onChange(filter.copy(listened = choice.takeUnless { isOn })) }
        }
        Chip(R.string.filter_downloaded, filter.downloaded) { onChange(filter.copy(downloaded = !filter.downloaded)) }
        Chip(R.string.filter_saved, filter.saved) { onChange(filter.copy(saved = !filter.saved)) }
        EpisodeFilter.Length.entries.forEach { choice ->
            val isOn = filter.length == choice
            Chip(choice.label, isOn) { onChange(filter.copy(length = choice.takeUnless { isOn })) }
        }
    }
}

@Composable
private fun Chip(
    label: Int,
    isOn: Boolean,
    onClick: () -> Unit,
) = FilterChip(selected = isOn, onClick = onClick, label = { Text(stringResource(label)) })

private val EpisodeFilter.Listened.label: Int
    get() =
        when (this) {
            EpisodeFilter.Listened.UNPLAYED -> R.string.filter_unplayed
            EpisodeFilter.Listened.IN_PROGRESS -> R.string.filter_in_progress
            EpisodeFilter.Listened.PLAYED -> R.string.filter_played
        }

private val EpisodeFilter.Length.label: Int
    get() =
        when (this) {
            EpisodeFilter.Length.SHORT -> R.string.filter_short
            EpisodeFilter.Length.MEDIUM -> R.string.filter_medium
            EpisodeFilter.Length.LONG -> R.string.filter_long
        }
