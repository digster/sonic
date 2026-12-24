package io.github.digster.sonic.ui.player

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SheetValue
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.rememberBottomSheetState
import androidx.compose.material3.rememberSliderState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import io.github.digster.sonic.R
import io.github.digster.sonic.core.model.BookmarkedEpisodes
import io.github.digster.sonic.core.model.Chapter
import io.github.digster.sonic.core.model.Chapters
import io.github.digster.sonic.core.model.EpisodeDigest
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.playback.DigestInPlay
import io.github.digster.sonic.core.playback.PlaybackProblem
import io.github.digster.sonic.core.playback.PlayerState
import io.github.digster.sonic.core.playback.SkipLengths
import io.github.digster.sonic.core.playback.SleepSetting
import io.github.digster.sonic.core.playback.SoundOutput
import io.github.digster.sonic.core.playback.SoundSettings
import io.github.digster.sonic.core.playback.Speaker
import io.github.digster.sonic.ui.components.Artwork
import io.github.digster.sonic.ui.components.SonicIcons
import kotlinx.coroutines.delay
import java.util.Locale
import kotlin.math.roundToInt

/** What the player screen can ask for. */
interface PlayerActions {
    fun togglePlayPause()

    fun seekBack()

    fun seekForward()

    fun seekTo(positionMs: Long)

    fun setSpeed(speed: Float)

    fun setSleep(setting: SleepSetting)
}

/** "12:34" or "1:02:03". */
fun clock(millis: Long): String {
    val total = (millis / 1000).coerceAtLeast(0)
    val (h, m, s) = Triple(total / 3600, total % 3600 / 60, total % 60)
    return if (h >
        0
    ) {
        String.format(Locale.ROOT, "%d:%02d:%02d", h, m, s)
    } else {
        String.format(Locale.ROOT, "%d:%02d", m, s)
    }
}

/** "1.2×", "2×". */
fun speedLabel(speed: Float): String {
    val tenths = (speed * 10).roundToInt()
    return if (tenths % 10 == 0) "${tenths / 10}×" else "${tenths / 10}.${tenths % 10}×"
}

private val PlaybackProblem.message: Int
    get() =
        when (this) {
            PlaybackProblem.CONNECTION -> R.string.problem_connection
            PlaybackProblem.GONE -> R.string.problem_gone
            PlaybackProblem.UNPLAYABLE -> R.string.problem_unplayable
            PlaybackProblem.OTHER -> R.string.problem_other
        }

/** The full player: artwork, scrubber, skips, speed and sleep timer (one thumb: controls low down). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PlayerScreen(
    state: PlayerState,
    sleep: SleepSetting,
    actions: PlayerActions,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
    onOpenUpNext: () -> Unit = {},
    /** Opens the playing episode's page (its show notes and chapters). */
    onOpenEpisode: () -> Unit = {},
    /** The playing episode's chapters, sorted; empty when it has none. */
    chapters: List<Chapter> = emptyList(),
    /** The words by which the show skips chapters; null when it is not followed. */
    skipRules: List<String>? = null,
    onSkipRules: (List<String>) -> Unit = {},
    /** The skip lengths in Settings, shown in the skip buttons. */
    skipLengths: SkipLengths = SkipLengths(),
    /** What is done to the sound, which the speed's dialog changes too; it takes effect at once. */
    sound: SoundSettings = SoundSettings(),
    onSound: (SoundSettings) -> Unit = {},
    /** Whether ads are skipped, which the speed's dialog changes too. */
    skipAds: Boolean = false,
    onSkipAds: (Boolean) -> Unit = {},
    /** The episode's ads, and the one that was skipped just now. */
    digest: DigestInPlay.State = DigestInPlay.State(),
    /** Bookmarks the moment of the tap: the episode then in the player, and its place. */
    onBookmark: (ref: EpisodeRef, positionSec: Long) -> Unit = { _, _ -> },
    /** Opens the playing episode's transcript; null when it has none. */
    onOpenTranscript: (() -> Unit)? = null,
    /** Shares the playing episode, at a place in it when one is given. */
    onShare: (ref: EpisodeRef, positionSec: Long?) -> Unit = { _, _ -> },
    /** Makes a clip of the playing episode, around a place in it. */
    onClip: (positionSec: Long) -> Unit = {},
    /** Where the sound comes out. */
    output: SoundOutput = SoundOutput.Phone(),
    /** Asks where to play; null when there is no choice (no Google Play services). */
    onChooseOutput: (() -> Unit)? = null,
    nowMillis: () -> Long = System::currentTimeMillis,
) {
    var showChapters by rememberSaveable { mutableStateOf(false) }
    val chapterIndex = Chapters.indexAt(chapters, state.positionMs)
    var showSpeed by rememberSaveable { mutableStateOf(false) }
    var showSleep by rememberSaveable { mutableStateOf(false) }
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = {},
                navigationIcon = {
                    IconButton(onClick = onClose) {
                        Icon(Icons.Filled.KeyboardArrowDown, contentDescription = stringResource(R.string.close_player))
                    }
                },
                actions = {
                    if (onOpenTranscript != null) {
                        IconButton(onClick = onOpenTranscript) {
                            Icon(SonicIcons.Transcript, contentDescription = stringResource(R.string.transcript))
                        }
                    }
                    val episode = state.episode
                    IconButton(
                        onClick = { episode?.let { onBookmark(it, state.positionMs / 1000) } },
                        enabled = episode != null,
                    ) {
                        Icon(SonicIcons.Flag, contentDescription = stringResource(R.string.bookmark_add))
                    }
                    if (episode != null) ShareButton(state.positionMs / 1000, onClip) { onShare(episode, it) }
                    IconButton(onClick = onOpenUpNext) {
                        Icon(SonicIcons.QueueMusic, contentDescription = stringResource(R.string.up_next))
                    }
                },
            )
        },
    ) { padding ->
        Column(
            Modifier.padding(padding).fillMaxSize().padding(horizontal = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            // The artwork takes the space that is left, so the controls stay on screen
            // however short the window (split screen, a small phone).
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                Artwork(state.artworkUrl, modifier = Modifier.widthIn(max = 360.dp))
            }
            Column(
                Modifier.fillMaxWidth().clickable(onClick = onOpenEpisode),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    state.title.orEmpty(),
                    style = MaterialTheme.typography.titleLarge,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    state.podcastTitle.orEmpty(),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            state.problem?.let { problem ->
                // Read out when it appears: nobody looks at the screen while listening.
                Row(
                    Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite },
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        stringResource(problem.message),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.error,
                        modifier = Modifier.weight(1f),
                    )
                    TextButton(onClick = actions::togglePlayPause) { Text(stringResource(R.string.search_try_again)) }
                }
            }
            Column(Modifier.fillMaxWidth()) {
                // "Chapter 3 of 6, The Tacoma film": a tap lists them all.
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) {
                        chapterLabel(chapters, chapterIndex)?.let { label ->
                            Text(
                                label,
                                style = MaterialTheme.typography.labelLarge,
                                color = MaterialTheme.colorScheme.primary,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier =
                                    Modifier.fillMaxWidth().clickable { showChapters = true }.padding(vertical = 4.dp),
                            )
                        }
                    }
                    AdButton(digest, state.positionMs, actions::seekTo)
                }
                Scrubber(state, actions, chapters, digest.ads)
            }
            // With chapters, previous and next chapter flank the skips (plan: "skip to next chapter").
            val hasChapters = chapters.isNotEmpty()
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(if (hasChapters) 8.dp else 24.dp),
            ) {
                if (hasChapters) {
                    IconButton(onClick = { actions.seekTo(Chapters.previousStart(chapters, state.positionMs)) }) {
                        Icon(SonicIcons.SkipPrevious, contentDescription = stringResource(R.string.previous_chapter))
                    }
                }
                SkipButton(
                    SonicIcons.SkipBack,
                    "${skipLengths.backSec}",
                    pluralStringResource(R.plurals.skip_back, skipLengths.backSec, skipLengths.backSec),
                    actions::seekBack,
                )
                FilledIconButton(onClick = actions::togglePlayPause, modifier = Modifier.size(80.dp)) {
                    Icon(
                        if (state.isPlaying) SonicIcons.Pause else Icons.Filled.PlayArrow,
                        contentDescription = stringResource(if (state.isPlaying) R.string.pause else R.string.play),
                        modifier = Modifier.size(40.dp),
                    )
                }
                SkipButton(
                    SonicIcons.SkipForward,
                    "${skipLengths.forwardSec}",
                    pluralStringResource(R.plurals.skip_forward, skipLengths.forwardSec, skipLengths.forwardSec),
                    actions::seekForward,
                )
                if (hasChapters) {
                    val next = Chapters.nextStart(chapters, state.positionMs)
                    IconButton(onClick = { next?.let(actions::seekTo) }, enabled = next != null) {
                        Icon(SonicIcons.SkipNext, contentDescription = stringResource(R.string.next_chapter))
                    }
                }
            }
            Row(
                Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TextButton(
                    onClick = { showSpeed = true },
                ) { Text(stringResource(R.string.speed_button, speedLabel(state.speed))) }
                // A long name gives way, so the speed and the timer stay whole.
                if (onChooseOutput != null) OutputButton(output, onChooseOutput, Modifier.weight(1f, fill = false))
                TextButton(onClick = { showSleep = true }) {
                    Icon(SonicIcons.Timer, contentDescription = null, modifier = Modifier.padding(end = 8.dp))
                    Text(sleepLabel(sleep, nowMillis))
                }
            }
        }
    }
    if (showSpeed) {
        val isCasting = output is SoundOutput.On
        SpeedDialog(
            state.speed,
            sound.takeUnless { isCasting },
            onSound,
            skipAds,
            onSkipAds,
            onDismiss = { showSpeed = false },
        ) {
            actions.setSpeed(it)
            showSpeed = false
        }
    }
    if (showSleep) {
        SleepDialog(sleep, nowMillis, hasChapters = chapters.isNotEmpty(), onDismiss = { showSleep = false }) {
            actions.setSleep(it)
            showSleep = false
        }
    }
    if (showChapters && chapters.isNotEmpty()) {
        ChaptersSheet(chapters, chapterIndex, skipRules, onSkipRules, onDismiss = { showChapters = false }) {
            actions.seekTo(it.startMs)
            showChapters = false
        }
    }
}

/** In an ad, a button past it. After one that Sonic skipped, the way back, for some seconds. */
@Composable
private fun AdButton(
    digest: DigestInPlay.State,
    positionMs: Long,
    onSeek: (Long) -> Unit,
) {
    val skipped = digest.skipped?.takeIf { it.isRecentAt(positionMs) }
    val ad = digest.adAt(positionMs)
    when {
        skipped != null -> {
            // Said aloud: the episode jumped, and nobody looks at the screen while listening.
            TextButton(
                onClick = { onSeek(skipped.fromMs) },
                modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
            ) { Text(stringResource(R.string.ad_skipped)) }
        }

        ad != null -> {
            TextButton(onClick = { onSeek(ad.endMs) }) { Text(stringResource(R.string.skip_ad)) }
        }
    }
}

/** The speaker that plays, by name; or a button to choose one. */
@Composable
private fun OutputButton(
    output: SoundOutput,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val name = (output as? SoundOutput.On)?.speaker?.name
    val connecting = (output as? SoundOutput.Connecting)?.name
    if (name == null && connecting == null) {
        IconButton(onClick = onClick, modifier = modifier) {
            Icon(
                SonicIcons.Cast,
                contentDescription = stringResource(R.string.cast),
                tint = MaterialTheme.colorScheme.primary,
            )
        }
        return
    }
    val label =
        if (name !=
            null
        ) {
            stringResource(R.string.cast_on, name)
        } else {
            stringResource(R.string.cast_connecting, connecting.orEmpty())
        }
    TextButton(onClick = onClick, modifier = modifier) {
        Icon(
            if (name != null) SonicIcons.CastConnected else SonicIcons.Cast,
            contentDescription = label,
            modifier = Modifier.padding(end = 8.dp),
        )
        Text(name ?: connecting.orEmpty(), maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** Asks whether to share the episode, or the moment it was at when the button was tapped. */
@Composable
private fun ShareButton(
    positionSec: Long,
    onClip: (positionSec: Long) -> Unit,
    onShare: (positionSec: Long?) -> Unit,
) {
    // The moment of the tap: the episode plays on while the menu is open.
    var moment by rememberSaveable { mutableStateOf<Long?>(null) }
    Box {
        IconButton(onClick = { moment = positionSec }) {
            Icon(Icons.Filled.Share, contentDescription = stringResource(R.string.share))
        }
        val at = moment ?: 0
        DropdownMenu(expanded = moment != null, onDismissRequest = { moment = null }) {
            DropdownMenuItem(text = { Text(stringResource(R.string.share_episode)) }, onClick = {
                moment = null
                onShare(null)
            })
            DropdownMenuItem(
                text = { Text(stringResource(R.string.share_from, BookmarkedEpisodes.moment(at))) },
                enabled = at > 0,
                onClick = {
                    moment = null
                    onShare(at)
                },
            )
            DropdownMenuItem(text = { Text(stringResource(R.string.share_clip)) }, onClick = {
                moment = null
                onClip(at)
            })
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Scrubber(
    state: PlayerState,
    actions: PlayerActions,
    chapters: List<Chapter>,
    ads: List<EpisodeDigest.Ad>,
) {
    val duration = state.durationMs
    // While dragging, the thumb follows the finger and the times preview the drop point;
    // the seek happens on release. Otherwise the thumb follows playback.
    var dragging by remember { mutableStateOf(false) }
    val slider = rememberSliderState()
    val playedFraction = if (duration == null) 0f else (state.positionMs.toFloat() / duration).coerceIn(0f, 1f)
    LaunchedEffect(playedFraction, dragging) { if (!dragging) slider.value = playedFraction }
    val position = if (dragging && duration != null) (slider.value * duration).toLong() else state.positionMs
    Column(Modifier.fillMaxWidth()) {
        if (duration == null) {
            LinearProgressIndicator(Modifier.fillMaxWidth().padding(vertical = 18.dp))
        } else {
            Slider(
                state = slider,
                onValueChange = {
                    dragging = true
                    slider.value = it
                },
                onValueChangeFinished = {
                    actions.seekTo((slider.value * duration).toLong())
                    dragging = false
                },
                modifier = Modifier.semantics { contentDescription = "Position" },
                track = { sliderState ->
                    Box(contentAlignment = Alignment.Center) {
                        if (chapters.size > 1) {
                            ChapterTrack(sliderState, chapters.map { it.startMs.toFloat() / duration })
                        } else {
                            SliderDefaults.Track(sliderState = sliderState)
                        }
                        if (ads.isNotEmpty()) AdMarks(ads, duration)
                    }
                },
            )
        }
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(clock(position), style = MaterialTheme.typography.labelMedium)
            Text(duration?.let { "−" + clock(it - position) }.orEmpty(), style = MaterialTheme.typography.labelMedium)
        }
    }
}

@Composable
private fun SkipButton(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    seconds: String,
    description: String,
    onClick: () -> Unit,
) {
    IconButton(onClick = onClick, modifier = Modifier.size(64.dp), colors = IconButtonDefaults.iconButtonColors()) {
        Box(contentAlignment = Alignment.Center) {
            Icon(icon, contentDescription = description, modifier = Modifier.size(44.dp))
            Text(seconds, style = MaterialTheme.typography.labelSmall, modifier = Modifier.padding(top = 6.dp))
        }
    }
}

@Composable
private fun sleepLabel(
    sleep: SleepSetting,
    nowMillis: () -> Long,
): String =
    when (sleep) {
        SleepSetting.Off -> {
            stringResource(R.string.sleep_off_label)
        }

        SleepSetting.EndOfEpisode -> {
            stringResource(R.string.sleep_end_of_episode)
        }

        SleepSetting.EndOfChapter -> {
            stringResource(R.string.sleep_end_of_chapter)
        }

        is SleepSetting.At -> {
            // Count down once a second while the timer runs.
            var now by remember { mutableLongStateOf(nowMillis()) }
            LaunchedEffect(sleep) {
                while (true) {
                    now = nowMillis()
                    delay(1_000)
                }
            }
            clock(sleep.untilMillis - now)
        }
    }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SpeedDialog(
    current: Float,
    /** Null on a speaker, which plays the episode as it is, and at twice the speed at most. */
    sound: SoundSettings?,
    onSound: (SoundSettings) -> Unit,
    skipAds: Boolean,
    onSkipAds: (Boolean) -> Unit,
    onDismiss: () -> Unit,
    onSet: (Float) -> Unit,
) {
    // 0.5x to 3x in steps of 0.1: 26 values, so 24 steps between the ends; to 2x on a speaker.
    val speeds = if (sound == null) Speaker.SPEEDS else 0.5f..3f
    val steps = ((speeds.endInclusive - speeds.start) * 10).roundToInt() - 1
    val slider = rememberSliderState(current.coerceIn(speeds), steps, speeds)
    val speed = (slider.value * 10).roundToInt() / 10f
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.speed_title)) },
        text = {
            Column(
                Modifier.verticalScroll(rememberScrollState()),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(speedLabel(speed), style = MaterialTheme.typography.headlineMedium)
                Slider(state = slider, onValueChange = { slider.value = it }, onValueChangeFinished = {})
                Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                    listOf(1f, 1.2f, 1.5f, 2f).forEach { preset ->
                        TextButton(onClick = { slider.value = preset }) { Text(speedLabel(preset)) }
                    }
                }
                HorizontalDivider(Modifier.padding(vertical = 8.dp))
                if (sound != null) {
                    SoundSwitches(sound, onSound)
                } else {
                    Text(
                        stringResource(R.string.cast_sound),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                // A speaker skips them too: that is a matter of places, not of sound.
                SoundSwitch(
                    stringResource(R.string.skip_ads),
                    stringResource(R.string.skip_ads_body),
                    skipAds,
                    onSkipAds,
                )
            }
        },
        confirmButton = { TextButton(onClick = { onSet(speed) }) { Text(stringResource(R.string.done)) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
}

/** Trim silence and voice boost, each with what it does; the whole row switches. */
@Composable
fun SoundSwitches(
    sound: SoundSettings,
    onSound: (SoundSettings) -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(modifier) {
        SoundSwitch(
            stringResource(R.string.trim_silence),
            stringResource(R.string.trim_silence_body),
            sound.trimSilence,
        ) { onSound(sound.copy(trimSilence = it)) }
        SoundSwitch(
            stringResource(R.string.voice_boost),
            stringResource(R.string.voice_boost_body),
            sound.voiceBoost,
        ) { onSound(sound.copy(voiceBoost = it)) }
    }
}

@Composable
private fun SoundSwitch(
    title: String,
    body: String,
    on: Boolean,
    onChange: (Boolean) -> Unit,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .toggleable(value = on, role = Role.Switch, onValueChange = onChange)
            .padding(vertical = 8.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyLarge)
            Text(
                body,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        Switch(checked = on, onCheckedChange = null)
    }
}

@Composable
private fun SleepDialog(
    current: SleepSetting,
    nowMillis: () -> Long,
    hasChapters: Boolean,
    onDismiss: () -> Unit,
    onSet: (SleepSetting) -> Unit,
) {
    val minutes = listOf(5, 15, 30, 45, 60)
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(stringResource(R.string.sleep_title)) },
        text = {
            // Scrolls when the window is too short for every option.
            Column(Modifier.verticalScroll(rememberScrollState())) {
                SleepOption(stringResource(R.string.sleep_off), current == SleepSetting.Off) { onSet(SleepSetting.Off) }
                minutes.forEach { m ->
                    SleepOption(pluralStringResource(R.plurals.sleep_minutes, m, m), selected = false) {
                        onSet(SleepSetting.At(nowMillis() + m * 60_000L))
                    }
                }
                // Only an episode with chapters can stop at the end of one.
                if (hasChapters) {
                    SleepOption(stringResource(R.string.sleep_end_of_chapter), current == SleepSetting.EndOfChapter) {
                        onSet(SleepSetting.EndOfChapter)
                    }
                }
                SleepOption(stringResource(R.string.sleep_end_of_episode), current == SleepSetting.EndOfEpisode) {
                    onSet(SleepSetting.EndOfEpisode)
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(stringResource(R.string.cancel)) } },
    )
}

@Composable
private fun SleepOption(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        RadioButton(selected = selected, onClick = onClick)
        Text(label)
    }
}

/** The bar above the tabs while something is loaded: tap to open the player. */
@Composable
fun MiniPlayer(
    state: PlayerState,
    onTogglePlayPause: () -> Unit,
    onOpen: () -> Unit,
    modifier: Modifier = Modifier,
    /** The speaker that plays; null for the phone. */
    speaker: String? = null,
) {
    Surface(modifier = modifier.fillMaxWidth().clickable(onClick = onOpen), tonalElevation = 3.dp) {
        Column {
            val duration = state.durationMs
            if (duration != null) {
                LinearProgressIndicator(
                    progress = { (state.positionMs.toFloat() / duration).coerceIn(0f, 1f) },
                    modifier = Modifier.fillMaxWidth(),
                    drawStopIndicator = {},
                    gapSize = 0.dp,
                )
            }
            Row(
                Modifier.padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Artwork(state.artworkUrl, size = 40.dp)
                Column(Modifier.weight(1f)) {
                    Text(
                        state.title.orEmpty(),
                        style = MaterialTheme.typography.titleSmall,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val problem = state.problem
                    Text(
                        when {
                            problem != null -> stringResource(problem.message)
                            speaker != null -> stringResource(R.string.cast_on, speaker)
                            else -> state.podcastTitle.orEmpty()
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color =
                            when {
                                problem != null -> MaterialTheme.colorScheme.error
                                speaker != null -> MaterialTheme.colorScheme.primary
                                else -> MaterialTheme.colorScheme.onSurfaceVariant
                            },
                        // The show's name on one line; why it does not play is worth two.
                        maxLines = if (problem != null) 2 else 1,
                        overflow = TextOverflow.Ellipsis,
                        textAlign = TextAlign.Start,
                    )
                }
                IconButton(onClick = onTogglePlayPause) {
                    Icon(
                        if (state.isPlaying) SonicIcons.Pause else Icons.Filled.PlayArrow,
                        contentDescription = stringResource(if (state.isPlaying) R.string.pause else R.string.play),
                    )
                }
            }
        }
    }
}

/** Every chapter of the playing episode; a tap goes to it. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ChaptersSheet(
    chapters: List<Chapter>,
    currentIndex: Int?,
    skipRules: List<String>?,
    onSkipRules: (List<String>) -> Unit,
    onDismiss: () -> Unit,
    onSelect: (Chapter) -> Unit,
) {
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded)),
    ) {
        Text(
            stringResource(R.string.chapters),
            style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
        )
        ChapterList(
            chapters,
            currentIndex,
            onSelect,
            Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp),
            skipRules,
            onSkipRules,
        )
    }
}
