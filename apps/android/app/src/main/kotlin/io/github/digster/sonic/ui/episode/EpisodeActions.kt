package io.github.digster.sonic.ui.episode

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Text
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.DownloadEntity
import io.github.digster.sonic.core.data.db.DownloadState
import io.github.digster.sonic.core.model.EpisodeRef

/** The episode an actions sheet is open for. */
data class EpisodeTarget(
    val ref: EpisodeRef,
    val title: String,
    val played: Boolean,
)

/** What can be done with an episode from any list. */
interface EpisodeActionHandler {
    fun play(ref: EpisodeRef)

    fun playNext(ref: EpisodeRef)

    fun playLast(ref: EpisodeRef)

    fun setPlayed(
        ref: EpisodeRef,
        played: Boolean,
    )

    /** Asks which playlist the episode goes into. */
    fun addToPlaylist(target: EpisodeTarget)

    fun download(ref: EpisodeRef)

    fun setSaved(
        ref: EpisodeRef,
        saved: Boolean,
    )

    /** Cancels a download on its way, or deletes a finished one. */
    fun removeDownload(ref: EpisodeRef)

    /** Hands the episode to another app, at [positionSec] when given. */
    fun share(
        ref: EpisodeRef,
        positionSec: Long? = null,
    )
}

/**
 * The sheet an episode's "more" button (or a long press) opens. Every action
 * closes it; the caller says what happened (a snackbar) where that is not obvious.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EpisodeActionsSheet(
    target: EpisodeTarget,
    handler: EpisodeActionHandler,
    onDismiss: () -> Unit,
    /** The episode's download, if it has one: decides between Download, Cancel and Remove. */
    download: DownloadEntity? = null,
    /** Whether it is saved: decides between Save and Remove from saved. */
    saved: Boolean = false,
) {
    // A short list of actions: open it fully, so the last one is never below the fold.
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded)),
    ) {
        // Scrolls when the screen is short (landscape, split screen).
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Text(
                target.title,
                style = MaterialTheme.typography.titleMedium,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(horizontal = 24.dp, vertical = 8.dp),
            )
            Action(stringResource(R.string.play_now)) {
                handler.play(target.ref)
                onDismiss()
            }
            Action(stringResource(R.string.play_next)) {
                handler.playNext(target.ref)
                onDismiss()
            }
            Action(stringResource(R.string.play_last)) {
                handler.playLast(target.ref)
                onDismiss()
            }
            Action(stringResource(R.string.add_to_playlist)) {
                handler.addToPlaylist(target)
                onDismiss()
            }
            Action(stringResource(if (saved) R.string.unsave else R.string.save_episode)) {
                handler.setSaved(target.ref, !saved)
                onDismiss()
            }
            val downloadLabel =
                when (download?.state) {
                    null, DownloadState.FAILED -> R.string.download
                    DownloadState.QUEUED, DownloadState.DOWNLOADING -> R.string.cancel_download
                    DownloadState.DONE -> R.string.remove_download
                }
            Action(stringResource(downloadLabel)) {
                if (downloadLabel ==
                    R.string.download
                ) {
                    handler.download(target.ref)
                } else {
                    handler.removeDownload(target.ref)
                }
                onDismiss()
            }
            Action(stringResource(R.string.share)) {
                handler.share(target.ref)
                onDismiss()
            }
            Action(stringResource(if (target.played) R.string.mark_unplayed else R.string.mark_played)) {
                handler.setPlayed(target.ref, !target.played)
                onDismiss()
            }
        }
    }
}

/** One row of the sheet: the whole width is the touch target. */
@Composable
private fun Action(
    label: String,
    onClick: () -> Unit,
) {
    Text(
        label,
        style = MaterialTheme.typography.bodyLarge,
        modifier = Modifier.fillMaxWidth().clickable(onClick = onClick).padding(horizontal = 24.dp, vertical = 16.dp),
    )
}
