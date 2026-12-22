package io.github.digster.sonic.ui.components

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.SwipeToDismissBox
import androidx.compose.material3.rememberSwipeToDismissBoxState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.model.EpisodeRef
import sh.calvin.reorderable.ReorderableItem
import sh.calvin.reorderable.rememberReorderableLazyListState

/** An episode in a list the listener puts in order by hand: Up Next or a playlist. */
data class OrderedEpisode(
    val ref: EpisodeRef,
    val title: String,
    val supporting: String?,
    val state: EpisodeState,
    val durationSec: Long?,
    val imageUrl: String?,
    /** False when its audio is unknown: the row is dimmed and it cannot be played. */
    val playable: Boolean = true,
    /** Its show's name, where [supporting] may say something else. */
    val show: String? = null,
) {
    /** The list key; an episode is in such a list at most once, so its reference is unique. */
    val key: String get() = "${ref.podcastId}/${ref.guid}"
}

/**
 * A list of episodes to reorder and prune. Rows are dragged by their handle and
 * swiped away to remove; screen readers get "Move up", "Move down" and "Remove"
 * as custom actions instead, because neither gesture is reachable without sight.
 *
 * The rows on screen follow [episodes], but a drag changes them at once and the
 * new order goes to [onReorder] when the finger lifts: one write per drag, not
 * one per row passed. [empty] shows once the last row is gone, without waiting
 * for the database. [header] items sit above the rows and do not move.
 *
 * [onPlay] gets the episode to play and the playable ones after it, in screen
 * order. A tap plays, unless [onOpen] is given: then a tap opens the episode and
 * a round button plays it, as in the lists that cannot be reordered.
 */
@Composable
fun ReorderableEpisodeList(
    episodes: List<OrderedEpisode>,
    onPlay: (episode: OrderedEpisode, following: List<OrderedEpisode>) -> Unit,
    onRemove: (EpisodeRef) -> Unit,
    onReorder: (List<EpisodeRef>) -> Unit,
    modifier: Modifier = Modifier,
    contentPadding: PaddingValues = PaddingValues(),
    onOpen: ((EpisodeRef) -> Unit)? = null,
    /** The episode playing now, for its pause button; null while nothing plays. */
    nowPlaying: EpisodeRef? = null,
    empty: @Composable () -> Unit = {},
    header: LazyListScope.() -> Unit = {},
) {
    var items by remember(episodes) { mutableStateOf(episodes) }
    val haptics = LocalHapticFeedback.current
    val listState = rememberLazyListState()
    val reorderState =
        rememberReorderableLazyListState(listState) { from, to ->
            // Positions come by key, so header items above the rows do not shift them.
            val fromIndex = items.indexOfFirst { it.key == from.key }
            val toIndex = items.indexOfFirst { it.key == to.key }
            if (fromIndex < 0 || toIndex < 0) return@rememberReorderableLazyListState
            items = items.toMutableList().apply { add(toIndex, removeAt(fromIndex)) }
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

    fun remove(episode: OrderedEpisode) {
        items = items - episode
        onRemove(episode.ref)
    }

    if (items.isEmpty()) {
        Box(modifier.padding(contentPadding)) { empty() }
        return
    }
    val moveUp = stringResource(R.string.move_up)
    val moveDown = stringResource(R.string.move_down)
    val removeLabel = stringResource(R.string.remove)
    LazyColumn(modifier.fillMaxSize(), state = listState, contentPadding = contentPadding) {
        header()
        itemsIndexed(items, key = { _, episode -> episode.key }) { index, episode ->
            ReorderableItem(reorderState, key = episode.key) { dragging ->
                val play = { onPlay(episode, items.drop(index + 1).filter { it.playable }) }
                val elevation by animateDpAsState(if (dragging) 8.dp else 0.dp, label = "drag elevation")
                val dismissState = rememberSwipeToDismissBoxState()
                SwipeToDismissBox(
                    state = dismissState,
                    backgroundContent = { RemoveBackground() },
                    enableDismissFromStartToEnd = false,
                    onDismiss = { remove(episode) },
                ) {
                    Surface(shadowElevation = elevation) {
                        EpisodeListItem(
                            title = episode.title,
                            supporting = episode.supporting,
                            state = episode.state,
                            durationSec = episode.durationSec,
                            imageUrl = episode.imageUrl,
                            onClick = {
                                if (onOpen != null) {
                                    onOpen(episode.ref)
                                } else if (episode.playable) {
                                    play()
                                }
                            },
                            onPlay = play.takeIf { onOpen != null && episode.playable },
                            playing = nowPlaying == episode.ref,
                            modifier =
                                Modifier
                                    .alpha(if (episode.playable) 1f else 0.5f)
                                    .semantics {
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
                                                    remove(episode)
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
                                    Icon(SonicIcons.DragHandle, contentDescription = stringResource(R.string.reorder))
                                }
                            },
                        )
                    }
                }
            }
        }
    }
}

/** What shows under a row as it is swiped away. */
@Composable
private fun RemoveBackground() {
    Box(
        Modifier.fillMaxSize().background(MaterialTheme.colorScheme.errorContainer).padding(horizontal = 24.dp),
        contentAlignment = Alignment.CenterEnd,
    ) {
        Icon(Icons.Filled.Delete, contentDescription = null, tint = MaterialTheme.colorScheme.onErrorContainer)
    }
}
