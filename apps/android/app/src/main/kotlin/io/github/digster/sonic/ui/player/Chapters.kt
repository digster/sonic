package io.github.digster.sonic.ui.player

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.SliderState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.model.Chapter

/** "Chapter 3 of 6, The Tacoma film", as the plan's player mockup reads; null with no chapters. */
@Composable
fun chapterLabel(
    chapters: List<Chapter>,
    index: Int?,
): String? {
    if (chapters.isEmpty() || index == null) return null
    val title = chapters[index].title
    return if (title == null) {
        stringResource(R.string.chapter_label, index + 1, chapters.size)
    } else {
        stringResource(R.string.chapter_label_titled, index + 1, chapters.size, title)
    }
}

/**
 * An episode's chapters: start time and title, the one playing marked; a tap
 * goes to it. Used by the player's chapters sheet and the episode page.
 */
@Composable
fun ChapterList(
    chapters: List<Chapter>,
    currentIndex: Int?,
    onSelect: (Chapter) -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier) {
        chapters.forEachIndexed { index, chapter ->
            val current = index == currentIndex
            Row(
                Modifier
                    .fillMaxWidth()
                    .semantics { selected = current }
                    .clickable { onSelect(chapter) }
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    clock(chapter.startMs),
                    style = MaterialTheme.typography.labelLarge,
                    color =
                        if (current) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.widthIn(min = 56.dp),
                )
                Text(
                    chapter.title ?: stringResource(R.string.chapter_label, index + 1, chapters.size),
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = if (current) FontWeight.SemiBold else null,
                    color = if (current) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

/**
 * The scrubber's track cut into chapters (plan: "The scrubber shows the
 * episode's shape. It is cut into chapters."), with the played part filled.
 * [starts] are the chapters' starts as fractions of the episode.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ChapterTrack(
    state: SliderState,
    starts: List<Float>,
) {
    val played = MaterialTheme.colorScheme.primary
    val rest = MaterialTheme.colorScheme.secondaryContainer
    Canvas(Modifier.fillMaxWidth().height(TRACK_HEIGHT)) {
        val gap = 4.dp.toPx()
        val radius = CornerRadius(size.height / 2)
        // The player's scrubber runs from 0 to 1, so its value is the played fraction.
        val playedX = state.value.coerceIn(0f, 1f) * size.width
        // Segment edges: each chapter start inside the episode, then the end.
        val edges = starts.filter { it > 0f && it < 1f }.sorted() + 1f
        var from = 0f
        for (to in edges) {
            val left = from * size.width + if (from > 0f) gap / 2 else 0f
            val right = to * size.width - if (to < 1f) gap / 2 else 0f
            if (right > left) {
                drawRoundRect(rest, Offset(left, 0f), Size(right - left, size.height), radius)
                if (playedX > left) {
                    drawRoundRect(played, Offset(left, 0f), Size(minOf(playedX, right) - left, size.height), radius)
                }
            }
            from = to
        }
    }
}

private val TRACK_HEIGHT = 12.dp
