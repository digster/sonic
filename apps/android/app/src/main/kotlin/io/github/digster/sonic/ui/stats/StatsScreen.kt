package io.github.digster.sonic.ui.stats

import android.text.format.DateFormat
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalLocale
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.Heard
import io.github.digster.sonic.core.data.db.HeardShow
import io.github.digster.sonic.core.model.ListeningStats
import io.github.digster.sonic.core.model.StatsPeriod
import io.github.digster.sonic.ui.components.Artwork
import io.github.digster.sonic.ui.components.Formatting
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.time.temporal.WeekFields
import java.util.Locale
import kotlin.math.ceil

/**
 * How long was listened: in a week, a month or a year, or in all, on every device
 * that syncs, as bars and by show. A tap on a bar says what it stands for. [heard]
 * is null while loading.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun StatsScreen(
    heard: Heard?,
    onBack: () -> Unit,
    onOpenShow: (podcastId: String) -> Unit,
    modifier: Modifier = Modifier,
    today: LocalDate = LocalDate.now(),
    zone: ZoneId = ZoneId.systemDefault(),
) {
    var period by rememberSaveable { mutableStateOf(StatsPeriod.WEEK) }
    // Which week, month or year: the one this day is in.
    var on by rememberSaveable { mutableStateOf(today) }
    var selected by rememberSaveable { mutableStateOf<LocalDate?>(null) }
    val locale = LocalLocale.current.platformLocale
    val stats =
        remember(heard, period, on, zone, locale) {
            heard?.let { ListeningStats.of(it.stretches, period, on, zone, WeekFields.of(locale).firstDayOfWeek) }
        }
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.stats_title)) },
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
            )
        },
    ) { padding ->
        if (heard == null || stats == null) return@Scaffold
        LazyColumn(Modifier.padding(padding).fillMaxSize()) {
            item(key = "period") {
                SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp)) {
                    StatsPeriod.entries.forEachIndexed { index, choice ->
                        SegmentedButton(
                            selected = period == choice,
                            onClick = {
                                period = choice
                                on = today
                                selected = null
                            },
                            shape = SegmentedButtonDefaults.itemShape(index, StatsPeriod.entries.size),
                            icon = {},
                        ) { Text(stringResource(choice.label), maxLines = 1) }
                    }
                }
            }
            item(key = "summary") {
                Summary(
                    stats,
                    period,
                    on,
                    today,
                    selected = stats.bars.find { it.start == selected },
                    onMove = {
                        on = it
                        selected = null
                    },
                )
            }
            // One bar would compare with nothing: the time above says it.
            if (stats.bars.size > 1) {
                item(key = "bars") {
                    Bars(stats.bars, period, selected, onSelect = { selected = it.takeIf { day -> day != selected } })
                }
            }
            if (stats.shows.isNotEmpty()) {
                item(key = "shows") {
                    Text(
                        stringResource(R.string.stats_shows),
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.padding(start = 16.dp, top = 24.dp, bottom = 4.dp).semantics { heading() },
                    )
                }
                val most = stats.shows.first().listenedSec
                items(stats.shows, key = { it.podcastId }) {
                    ShowTimeRow(it, heard.shows[it.podcastId], most) { onOpenShow(it.podcastId) }
                }
            }
        }
    }
}

private val StatsPeriod.label: Int
    get() =
        when (this) {
            StatsPeriod.WEEK -> R.string.stats_week
            StatsPeriod.MONTH -> R.string.stats_month
            StatsPeriod.YEAR -> R.string.stats_year
            StatsPeriod.ALL -> R.string.stats_all
        }

/** The period with the way to others, then its time, or the chosen bar's, and how many episodes. */
@Composable
private fun Summary(
    stats: ListeningStats,
    period: StatsPeriod,
    on: LocalDate,
    today: LocalDate,
    selected: ListeningStats.Bar?,
    onMove: (LocalDate) -> Unit,
) {
    Row(Modifier.fillMaxWidth().padding(top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        // Not taken away where they lead nowhere, or the name between them would jump about.
        IconButton(
            onClick = { onMove(period.moved(on, -1)) },
            enabled = stats.hasEarlier,
            modifier = Modifier.alpha(if (period == StatsPeriod.ALL) 0f else 1f),
        ) {
            Icon(
                Icons.AutoMirrored.Filled.KeyboardArrowLeft,
                contentDescription = stringResource(R.string.stats_earlier),
            )
        }
        Column(
            Modifier.weight(1f),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                selected?.let { barName(it.start, period) } ?: periodName(stats, period, on),
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Text(
                Formatting.duration(selected?.listenedSec ?: stats.listenedSec)
                    ?: stringResource(R.string.stats_nothing),
                style = MaterialTheme.typography.headlineMedium,
            )
            Text(
                pluralStringResource(R.plurals.stats_episodes, stats.episodes, stats.episodes) + " · " +
                    pluralStringResource(R.plurals.stats_finished, stats.finished, stats.finished),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                // It is about the whole period: a chosen bar has none of its own.
                modifier = Modifier.alpha(if (selected == null) 1f else 0f),
            )
        }
        val start = stats.bars.firstOrNull()?.start
        IconButton(
            onClick = { onMove(period.moved(on, 1)) },
            // There is a later one once it has begun.
            enabled = start != null && period != StatsPeriod.ALL && period.moved(start, 1) <= today,
            modifier = Modifier.alpha(if (period == StatsPeriod.ALL) 0f else 1f),
        ) {
            Icon(
                Icons.AutoMirrored.Filled.KeyboardArrowRight,
                contentDescription = stringResource(R.string.stats_later),
            )
        }
    }
}

/** The day [by] periods on. */
private fun StatsPeriod.moved(
    from: LocalDate,
    by: Long,
): LocalDate =
    when (this) {
        StatsPeriod.WEEK -> from.plusWeeks(by)
        StatsPeriod.MONTH -> from.plusMonths(by)
        StatsPeriod.YEAR -> from.plusYears(by)
        StatsPeriod.ALL -> from
    }

/** "20 – 26 Dec", "December 2026", "2026", "All time". */
@Composable
private fun periodName(
    stats: ListeningStats,
    period: StatsPeriod,
    on: LocalDate,
): String {
    val locale = LocalLocale.current.platformLocale
    return when (period) {
        StatsPeriod.WEEK -> {
            val days = localized("dMMM", locale)
            "${days.format(stats.bars.first().start)} – ${days.format(stats.bars.last().start)}"
        }

        StatsPeriod.MONTH -> {
            localized("MMMMyyyy", locale).format(on)
        }

        StatsPeriod.YEAR -> {
            on.year.toString()
        }

        StatsPeriod.ALL -> {
            stringResource(R.string.stats_all)
        }
    }
}

/** "Wednesday 23 December", "December 2026", "2026". */
@Composable
private fun barName(
    start: LocalDate,
    period: StatsPeriod,
): String {
    val locale = LocalLocale.current.platformLocale
    return when (period) {
        StatsPeriod.WEEK, StatsPeriod.MONTH -> localized("EEEEdMMMM", locale).format(start)
        StatsPeriod.YEAR -> localized("MMMMyyyy", locale).format(start)
        StatsPeriod.ALL -> start.year.toString()
    }
}

/** The locale's own order of [fields]. */
private fun localized(
    fields: String,
    locale: Locale,
) = DateTimeFormatter.ofPattern(DateFormat.getBestDateTimePattern(locale, fields), locale)

/** Under a bar: "M", "15", "J", "2026"; null where there is no room for one. */
private fun barLabel(
    start: LocalDate,
    period: StatsPeriod,
    locale: Locale,
): String? =
    when (period) {
        StatsPeriod.WEEK -> start.dayOfWeek.getDisplayName(TextStyle.NARROW_STANDALONE, locale)
        StatsPeriod.MONTH -> start.dayOfMonth.takeIf { it % 7 == 1 }?.toString()
        StatsPeriod.YEAR -> start.month.getDisplayName(TextStyle.NARROW_STANDALONE, locale)
        StatsPeriod.ALL -> start.year.toString()
    }

/** The time between two lines of the chart: a round one, of which up to three make its height. */
internal fun gridStep(mostSec: Long): Long {
    val rounds = longArrayOf(5, 10, 15, 30, 60, 120, 180, 300, 600, 1200, 1800, 3000, 6000)
    return (rounds.firstOrNull { it * 60 * 3 >= mostSec } ?: (ceil(mostSec / 3.0 / 360_000).toLong() * 6000)) * 60
}

/** A bar for each part of the period. One that is tapped is named above, and the others step back. */
@Composable
private fun Bars(
    bars: List<ListeningStats.Bar>,
    period: StatsPeriod,
    selected: LocalDate?,
    onSelect: (LocalDate) -> Unit,
) {
    val step = gridStep(bars.maxOf { it.listenedSec })
    val top = step * ceil(bars.maxOf { it.listenedSec }.toDouble() / step).toLong().coerceAtLeast(1)
    val locale = LocalLocale.current.platformLocale
    val line = MaterialTheme.colorScheme.outlineVariant
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp).padding(top = 16.dp)) {
        Box(Modifier.fillMaxWidth().height(CHART_HEIGHT)) {
            // The lines and what they stand for, behind the bars; the lowest is what the bars stand on.
            (0..top step step).forEach { at ->
                Row(
                    Modifier.fillMaxWidth().offset(y = CHART_HEIGHT * (1 - at.toFloat() / top) - LABEL_HEIGHT / 2),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    HorizontalDivider(Modifier.weight(1f).height(LABEL_HEIGHT).wrapContentHeight(), color = line)
                    Text(
                        if (at == 0L) "" else Formatting.duration(at).orEmpty(),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        textAlign = TextAlign.End,
                        maxLines = 1,
                        modifier = Modifier.width(AXIS_WIDTH).clearAndSetSemantics {},
                    )
                }
            }
            Row(Modifier.fillMaxSize().padding(end = AXIS_WIDTH)) {
                bars.forEach { bar ->
                    val name = barName(bar.start, period)
                    val time = Formatting.duration(bar.listenedSec) ?: stringResource(R.string.stats_nothing)
                    val description = stringResource(R.string.stats_bar, name, time)
                    // The whole column takes the tap: a short bar is hard to hit.
                    Box(
                        Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .clickable(remember { MutableInteractionSource() }, indication = null) {
                                onSelect(bar.start)
                            }.semantics {
                                contentDescription = description
                                this.selected = bar.start == selected
                            },
                        contentAlignment = Alignment.BottomCenter,
                    ) {
                        Box(
                            Modifier
                                .fillMaxWidth(BAR_SHARE)
                                .widthIn(max = 28.dp)
                                .fillMaxHeight(bar.listenedSec.toFloat() / top)
                                .alpha(if (selected == null || bar.start == selected) 1f else 0.35f)
                                .clip(RoundedCornerShape(topStart = 4.dp, topEnd = 4.dp))
                                .background(MaterialTheme.colorScheme.primary),
                        )
                    }
                }
            }
        }
        Row(Modifier.fillMaxWidth().padding(end = AXIS_WIDTH, top = 4.dp).clearAndSetSemantics {}) {
            bars.forEach { bar ->
                Text(
                    barLabel(bar.start, period, locale).orEmpty(),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    // A month's days are narrower than their numbers.
                    modifier = Modifier.weight(1f).wrapContentWidth(unbounded = true),
                )
            }
        }
    }
}

private val CHART_HEIGHT = 160.dp
private val LABEL_HEIGHT = 16.dp

// "1 h 30 min" fits.
private val AXIS_WIDTH = 64.dp
private const val BAR_SHARE = 0.7f

/** A show and its time, which a thin bar sets against the show with the most. */
@Composable
private fun ShowTimeRow(
    time: ListeningStats.ShowTime,
    show: HeardShow?,
    mostSec: Long,
    onOpen: () -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickable(enabled = show?.followed == true, onClick = onOpen)
            .padding(horizontal = 16.dp, vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Artwork(show?.imageUrl, size = 40.dp)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(
                    show?.title ?: stringResource(R.string.stats_unknown_show),
                    style = MaterialTheme.typography.titleSmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    Formatting.duration(time.listenedSec).orEmpty(),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            Box(
                Modifier
                    .fillMaxWidth((time.listenedSec.toFloat() / mostSec).coerceIn(0.01f, 1f))
                    .height(4.dp)
                    .clip(RoundedCornerShape(2.dp))
                    .background(MaterialTheme.colorScheme.primary),
            )
        }
    }
}
