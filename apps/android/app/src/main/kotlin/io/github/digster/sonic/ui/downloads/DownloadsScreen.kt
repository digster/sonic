package io.github.digster.sonic.ui.downloads

import android.text.format.Formatter
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.LargeTopAppBar
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.db.DownloadRow
import io.github.digster.sonic.core.data.db.DownloadState
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.components.EpisodeListItem
import io.github.digster.sonic.ui.components.EpisodeState

/**
 * Downloads: what is on this phone and what is on its way, newest first.
 * Tapping one opens it; its round button plays it (from the file once it is
 * here); its menu removes it.
 * [rows] is null while loading.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DownloadsScreen(
    rows: List<DownloadRow>?,
    bytesOnDisk: Long,
    wifiOnly: Boolean,
    onOpen: (DownloadRow) -> Unit,
    onMore: (DownloadRow) -> Unit,
    modifier: Modifier = Modifier,
    onPlay: (DownloadRow) -> Unit = {},
    /** The episode playing now, for its pause button; null while nothing plays. */
    nowPlaying: EpisodeRef? = null,
) {
    val context = LocalContext.current
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = { LargeTopAppBar(title = { Text(stringResource(R.string.nav_downloads)) }) },
    ) { padding ->
        when {
            rows == null -> {
                // still loading
            }

            rows.isEmpty() -> {
                Box(Modifier.padding(padding).fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                    Text(
                        stringResource(R.string.downloads_empty),
                        style = MaterialTheme.typography.bodyLarge,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.Center,
                    )
                }
            }

            else -> {
                LazyColumn(Modifier.padding(padding).fillMaxSize()) {
                    item(key = "total") {
                        Text(
                            stringResource(
                                R.string.downloads_total,
                                Formatter.formatShortFileSize(context, bytesOnDisk),
                            ),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                        )
                    }
                    items(rows, key = { "${it.podcastId}/${it.guid}" }) { row ->
                        EpisodeListItem(
                            title = row.title ?: row.guid,
                            supporting = row.podcastTitle,
                            state = EpisodeState.of(row.positionSec, row.durationSec, row.played),
                            durationSec = row.durationSec,
                            imageUrl = row.imageUrl,
                            onClick = { onOpen(row) },
                            onPlay = { onPlay(row) },
                            playing = nowPlaying == EpisodeRef(row.podcastId, row.guid),
                            onMore = { onMore(row) },
                            note = status(row, wifiOnly),
                            noteColor =
                                if (row.state == DownloadState.FAILED) {
                                    MaterialTheme.colorScheme.error
                                } else {
                                    Color.Unspecified
                                },
                        )
                    }
                }
            }
        }
    }
}

/** Where a download stands, in words: its size once here, else how far it has got or why not. */
@Composable
private fun status(
    row: DownloadRow,
    wifiOnly: Boolean,
): String {
    val context = LocalContext.current
    return when (row.state) {
        DownloadState.DONE -> {
            Formatter.formatShortFileSize(context, row.bytesDone)
        }

        DownloadState.QUEUED -> {
            stringResource(if (wifiOnly) R.string.download_waiting_wifi else R.string.download_waiting)
        }

        DownloadState.DOWNLOADING -> {
            val total = row.bytesTotal
            if (total != null && total > 0) {
                stringResource(R.string.download_progress, (row.bytesDone * 100 / total).toInt())
            } else {
                stringResource(R.string.download_progress_size, Formatter.formatShortFileSize(context, row.bytesDone))
            }
        }

        DownloadState.FAILED -> {
            stringResource(R.string.download_failed, row.error.orEmpty())
        }
    }
}
