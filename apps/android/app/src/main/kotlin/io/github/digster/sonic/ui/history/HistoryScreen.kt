package io.github.digster.sonic.ui.history

import android.text.format.DateFormat
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.ListeningHistory
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.HeardEpisode
import io.github.digster.sonic.ui.components.EpisodeListItem
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.components.Formatting
import io.github.digster.sonic.ui.components.SonicIcons
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Date

/**
 * What was listened to, by day, on every device that syncs: each episode with
 * the time spent on it that day. A tap opens the episode; its round button plays
 * it. Reaching the end of the list asks for the days before ([onMore]).
 * [history] is null while loading.
 */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
fun HistoryScreen(
    history: ListeningHistory?,
    onBack: () -> Unit,
    onOpen: (EpisodeRow) -> Unit,
    onPlay: (EpisodeRow) -> Unit,
    onEpisodeMore: (EpisodeRow) -> Unit,
    onMore: () -> Unit,
    modifier: Modifier = Modifier,
    /** The episode playing now, for its pause button; null while nothing plays. */
    nowPlaying: EpisodeRef? = null,
    onOpenStats: () -> Unit = {},
    today: LocalDate = LocalDate.now(),
) {
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.history_title)) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
                actions = {
                    if (history?.days?.isNotEmpty() == true) {
                        IconButton(onClick = onOpenStats) {
                            Icon(SonicIcons.Stats, contentDescription = stringResource(R.string.stats_title))
                        }
                    }
                },
            )
        },
    ) { padding ->
        if (history == null) return@Scaffold
        if (history.days.isEmpty()) {
            Box(Modifier.padding(padding).fillMaxSize().padding(32.dp), contentAlignment = Alignment.Center) {
                Text(
                    stringResource(R.string.history_empty),
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
            }
            return@Scaffold
        }
        LazyColumn(Modifier.padding(padding).fillMaxSize()) {
            history.days.forEach { day ->
                stickyHeader(key = day.date.toString()) { DayHeader(dayName(day.date, today), day.listenedSec) }
                items(day.episodes, key = { "${day.date}/${it.episode.podcastId}/${it.episode.guid}" }) { heard ->
                    HeardRow(heard, history.episodes[heard.episode], nowPlaying, onOpen, onPlay, onEpisodeMore)
                }
            }
            if (history.more) {
                item(key = "more") {
                    // Composed only once the list has been scrolled down to it.
                    LaunchedEffect(history) { onMore() }
                    LinearProgressIndicator(Modifier.fillMaxWidth().padding(16.dp))
                }
            }
        }
    }
}

/** "Today", "Yesterday", "Monday 14 December", and the year when it is another one. */
@Composable
private fun dayName(
    date: LocalDate,
    today: LocalDate,
): String =
    when (date) {
        today -> {
            stringResource(R.string.history_today)
        }

        today.minusDays(1) -> {
            stringResource(R.string.history_yesterday)
        }

        else -> {
            val locale = LocalLocale.current.platformLocale
            // The locale's own order: "Monday 14 December", "Monday, December 14".
            val fields = if (date.year == today.year) "EEEEdMMMM" else "EEEEdMMMMyyyy"
            remember(date, fields, locale) {
                DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, fields), locale).format(date)
            }
        }
    }

/** A day and how long was listened that day, which stays in sight while its episodes scroll. */
@Composable
private fun DayHeader(
    name: String,
    listenedSec: Long,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .background(MaterialTheme.colorScheme.surface)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            name,
            style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.weight(1f).semantics { heading() },
        )
        Formatting.duration(listenedSec)?.let {
            Text(it, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** An episode heard that day; one that nothing knows any more says so and leads nowhere. */
@Composable
private fun HeardRow(
    heard: HeardEpisode,
    episode: EpisodeRow?,
    nowPlaying: EpisodeRef?,
    onOpen: (EpisodeRow) -> Unit,
    onPlay: (EpisodeRow) -> Unit,
    onMore: (EpisodeRow) -> Unit,
) {
    val context = LocalContext.current
    val note =
        listOfNotNull(
            DateFormat.getTimeFormat(context).format(Date(heard.lastStartedAt)),
            Formatting.duration(heard.listenedSec)?.let { stringResource(R.string.history_listened, it) },
            if (heard.finished) stringResource(R.string.history_finished) else null,
        ).joinToString(" · ")
    val known = episode?.takeIf { it.title != null }
    if (known == null) {
        // Its show is not followed any more, and nothing kept its name: there is a time to show and no more.
        Column(Modifier.fillMaxWidth().padding(start = 76.dp, end = 16.dp).padding(vertical = 12.dp)) {
            Text(
                stringResource(R.string.history_unknown),
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text(
                note,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        return
    }
    EpisodeListItem(
        title = known.title ?: known.guid,
        supporting = known.podcastTitle,
        state = EpisodeState.of(known.positionSec, known.durationSec, known.played),
        durationSec = known.durationSec,
        imageUrl = known.imageUrl ?: known.podcastImageUrl,
        onClick = { onOpen(known) },
        onPlay = { onPlay(known) },
        playing = nowPlaying == heard.episode,
        onMore = { onMore(known) },
        note = note,
    )
}
