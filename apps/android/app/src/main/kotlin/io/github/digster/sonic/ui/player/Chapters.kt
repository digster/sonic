package io.github.digster.sonic.ui.player

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.SliderState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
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
import io.github.digster.sonic.core.data.ShowSettings
import io.github.digster.sonic.core.model.Chapter
import io.github.digster.sonic.core.model.ChapterSkips
import io.github.digster.sonic.core.model.EpisodeDigest
import io.github.digster.sonic.ui.components.SonicIcons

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
 *
 * With [skipRules], the words by which the show skips chapters, each has a button
 * that has its like always skipped (the words can be shortened first) or not any
 * more, and those that are skipped say so. Null for a show that has no settings,
 * as it is not followed.
 */
@Composable
fun ChapterList(
    chapters: List<Chapter>,
    currentIndex: Int?,
    onSelect: (Chapter) -> Unit,
    modifier: Modifier = Modifier,
    skipRules: List<String>? = null,
    onSkipRules: (List<String>) -> Unit = {},
    /** Asks for the words; a test puts its own here, as a dialog with a text field never settles in one. */
    askForWords: @Composable (title: String, onSkip: (String) -> Unit, onDismiss: () -> Unit) -> Unit =
        { title, onSkip, onDismiss -> SkipChapterDialog(title, onSkip, onDismiss) },
) {
    val skips = remember(chapters, skipRules) { ChapterSkips.of(skipRules.orEmpty(), chapters) }
    // The title of the chapter whose words are being chosen.
    var choosing by rememberSaveable { mutableStateOf<String?>(null) }
    Column(modifier) {
        chapters.forEachIndexed { index, chapter ->
            val current = index == currentIndex
            val skipped = skips.at(chapter.startMs) != null
            Row(
                Modifier
                    .fillMaxWidth()
                    .semantics { selected = current }
                    .clickable { onSelect(chapter) }
                    .padding(start = 16.dp, end = if (skipRules == null) 16.dp else 4.dp)
                    .heightIn(min = 48.dp),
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
                Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
                    Text(
                        chapter.title ?: stringResource(R.string.chapter_label, index + 1, chapters.size),
                        style = MaterialTheme.typography.bodyLarge,
                        fontWeight = if (current) FontWeight.SemiBold else null,
                        color =
                            when {
                                current -> MaterialTheme.colorScheme.primary
                                skipped -> MaterialTheme.colorScheme.onSurfaceVariant
                                else -> MaterialTheme.colorScheme.onSurface
                            },
                    )
                    if (skipped) {
                        Text(
                            stringResource(R.string.chapter_skipped),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }
                val title = chapter.title
                if (skipRules != null && title != null) {
                    val meant = skipRules.filter { ChapterSkips.matches(it, title) }
                    IconButton(onClick = {
                        if (meant.isEmpty()) choosing = title else onSkipRules(skipRules - meant.toSet())
                    }) {
                        Icon(
                            SonicIcons.SkipNext,
                            contentDescription =
                                stringResource(
                                    if (meant.isEmpty()) R.string.chapter_skip else R.string.chapter_unskip,
                                    title,
                                ),
                            tint =
                                if (meant.isEmpty()) {
                                    MaterialTheme.colorScheme.outline
                                } else {
                                    MaterialTheme.colorScheme.primary
                                },
                        )
                    }
                }
            }
        }
    }
    choosing?.let { title ->
        askForWords(
            title,
            {
                choosing = null
                onSkipRules(skipRules.orEmpty() + it)
            },
            { choosing = null },
        )
    }
}

/**
 * Asks by which words chapters are skipped: those of the one called [title], unless
 * some are taken out, or any when it is empty.
 */
@Composable
internal fun SkipChapterDialog(
    title: String,
    onSkip: (rule: String) -> Unit,
    onDismiss: () -> Unit,
) {
    var words by rememberSaveable { mutableStateOf(title) }
    val rule = ShowSettings.chapterRule(words)
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.chapter_skip_title)) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(R.string.chapter_skip_body))
                OutlinedTextField(
                    value = words,
                    onValueChange = { words = it },
                    label = { Text(stringResource(R.string.chapter_skip_words)) },
                    placeholder = { Text(stringResource(R.string.chapter_skip_example)) },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        },
        confirmButton = {
            TextButton(onClick = { rule?.let(onSkip) }, enabled = rule != null) {
                Text(stringResource(R.string.chapter_skip_confirm))
            }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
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

/** Where the ads are: a thin line along the scrubber's track, under its thumb. */
@Composable
internal fun AdMarks(
    ads: List<EpisodeDigest.Ad>,
    durationMs: Long,
) {
    val color = MaterialTheme.colorScheme.tertiary
    Canvas(Modifier.fillMaxWidth().height(4.dp)) {
        for (ad in ads) {
            val left = (ad.startMs.toFloat() / durationMs).coerceIn(0f, 1f) * size.width
            val right = (ad.endMs.toFloat() / durationMs).coerceIn(0f, 1f) * size.width
            val width = maxOf(right - left, 3.dp.toPx())
            drawRoundRect(color, Offset(left, 0f), Size(width, size.height), CornerRadius(size.height / 2))
        }
    }
}
