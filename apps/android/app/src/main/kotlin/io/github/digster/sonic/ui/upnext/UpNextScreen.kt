package io.github.digster.sonic.ui.upnext

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.QueueRow
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.components.EpisodeListItem
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.components.PlayerIcons
import sh.calvin.reorderable.ReorderableItem
import sh.calvin.reorderable.rememberReorderableLazyListState

private val QueueRow.ref: EpisodeRef get() = EpisodeRef(podcastId, guid)

/** A queue row's list key; an episode is in the queue at most once, so its reference is unique. */
private val QueueRow.key: String get() = "$podcastId/$guid"

/**
 * Up Next: what plays after the current episode, in order.
 *
 * Rows are dragged by their handle to reorder and swiped away to remove; screen
 * readers get "Move up", "Move down" and "Remove" as custom actions instead,
 * because neither gesture is reachable without sight. Tapping a row plays it now.
 *
 * [rows] is null while the queue loads, so the empty message does not flash.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun UpNextScreen(
    rows: List<QueueRow>?,
    onBack: () -> Unit,
    onPlay: (EpisodeRef) -> Unit,
    onRemove: (EpisodeRef) -> Unit,
    onReorder: (List<EpisodeRef>) -> Unit,
    onClear: () -> Unit,
    modifier: Modifier = Modifier,
) {
    // The list on screen. It follows the database, but a drag changes it at once and
    // the new order is written when the finger lifts: one write per drag, not per step.
    var items by remember(rows) { mutableStateOf(rows.orEmpty()) }
    var confirmClear by rememberSaveable { mutableStateOf(false) }
    val haptics = LocalHapticFeedback.current
    val listState = rememberLazyListState()
    val reorderState =
        rememberReorderableLazyListState(listState) { from, to ->
            items = items.toMutableList().apply { add(to.index, removeAt(from.index)) }
            haptics.performHapticFeedback(HapticFeedbackType.SegmentFrequentTick)
        }

    fun move(
        from: Int,
        to: Int,
    ) {
        if (to !in items.indices) return
        items = items.toMutableList().apply { add(to, removeAt(from)) }
        onReorder(items.map { it.ref })
    }

    fun remove(row: QueueRow) {
        items = items - row
        onRemove(row.ref)
    }

    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.up_next)) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
                actions = {
                    if (items.isNotEmpty()) {
                        TextButton(onClick = { confirmClear = true }) { Text(stringResource(R.string.clear_queue)) }
                    }
                },
            )
        },
    ) { padding ->
        if (rows != null && items.isEmpty()) {
            Box(Modifier.padding(padding).fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                Text(
                    stringResource(R.string.up_next_empty),
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
            }
            return@Scaffold
        }
        val moveUp = stringResource(R.string.move_up)
        val moveDown = stringResource(R.string.move_down)
        val removeLabel = stringResource(R.string.remove)
        LazyColumn(Modifier.padding(padding).fillMaxSize(), state = listState) {
            itemsIndexed(items, key = { _, row -> row.key }) { index, row ->
                ReorderableItem(reorderState, key = row.key) { dragging ->
                    val elevation by animateDpAsState(if (dragging) 8.dp else 0.dp, label = "drag elevation")
                    val dismissState = rememberSwipeToDismissBoxState()
                    SwipeToDismissBox(
                        state = dismissState,
                        backgroundContent = { RemoveBackground() },
                        enableDismissFromStartToEnd = false,
                        onDismiss = { remove(row) },
                    ) {
                        Surface(shadowElevation = elevation) {
                            EpisodeListItem(
                                title = row.title ?: row.guid,
                                supporting = row.podcastTitle,
                                state = EpisodeState.of(row.positionSec, row.durationSec, row.played),
                                durationSec = row.durationSec,
                                imageUrl = row.imageUrl,
                                onClick = { onPlay(row.ref) },
                                modifier =
                                    Modifier.semantics {
                                        customActions =
                                            listOfNotNull(
                                                CustomAccessibilityAction(moveUp) {
                                                    move(index, index - 1)
                                                    true
                                                }.takeIf { index > 0 },
                                                CustomAccessibilityAction(moveDown) {
                                                    move(index, index + 1)
                                                    true
                                                }.takeIf { index < items.lastIndex },
                                                CustomAccessibilityAction(removeLabel) {
                                                    remove(row)
                                                    true
                                                },
                                            )
                                    },
                                trailing = {
                                    IconButton(
                                        onClick = {},
                                        modifier =
                                            Modifier.draggableHandle(
                                                onDragStarted = {
                                                    haptics.performHapticFeedback(
                                                        HapticFeedbackType.GestureThresholdActivate,
                                                    )
                                                },
                                                onDragStopped = { onReorder(items.map { it.ref }) },
                                            ),
                                    ) {
                                        Icon(
                                            PlayerIcons.DragHandle,
                                            contentDescription = stringResource(R.string.reorder),
                                        )
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }
    }

    if (confirmClear) {
        AlertDialog(
            onDismissRequest = { confirmClear = false },
            title = { Text(stringResource(R.string.clear_queue_title)) },
            text = { Text(pluralStringResource(R.plurals.clear_queue_body, items.size, items.size)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmClear = false
                    items = emptyList()
                    onClear()
                }) { Text(stringResource(R.string.clear_queue)) }
            },
            dismissButton = {
                TextButton(onClick = { confirmClear = false }) { Text(stringResource(R.string.cancel)) }
            },
        )
    }
}

/** What shows under a row as it is swiped away. */
@Composable
private fun RemoveBackground() {
    Box(
        Modifier.fillMaxSize().background(MaterialTheme.colorScheme.errorContainer).padding(horizontal = 24.dp),
        contentAlignment = Alignment.CenterEnd,
    ) {
        Icon(
            Icons.Filled.Delete,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.onErrorContainer,
        )
    }
}
