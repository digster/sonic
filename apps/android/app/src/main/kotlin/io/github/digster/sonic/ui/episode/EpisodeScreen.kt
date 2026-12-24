package io.github.digster.sonic.ui.episode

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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.digster.sonic.R
import io.github.digster.sonic.core.data.BookmarkRepository
import io.github.digster.sonic.core.data.Credits
import io.github.digster.sonic.core.data.DigestRepository
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.SavedRepository
import io.github.digster.sonic.core.data.ShowSettings
import io.github.digster.sonic.core.data.chapters.ChaptersRepository
import io.github.digster.sonic.core.data.db.BookmarkEntity
import io.github.digster.sonic.core.data.db.DownloadEntity
import io.github.digster.sonic.core.data.db.DownloadState
import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.download.DownloadRepository
import io.github.digster.sonic.core.model.Chapter
import io.github.digster.sonic.core.model.EpisodeDigest
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.ui.bookmarks.BookmarkActions
import io.github.digster.sonic.ui.bookmarks.BookmarkItem
import io.github.digster.sonic.ui.components.Artwork
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.components.Formatting
import io.github.digster.sonic.ui.components.PeopleRow
import io.github.digster.sonic.ui.components.SonicIcons
import io.github.digster.sonic.ui.components.StateMarker
import io.github.digster.sonic.ui.components.SupportButton
import io.github.digster.sonic.ui.player.ChapterList
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

/** One episode as its page shows it. */
data class EpisodeUiState(
    val ref: EpisodeRef,
    val title: String,
    val podcastTitle: String?,
    /** True when its show is followed, so the show page exists. */
    val followed: Boolean,
    val imageUrl: String?,
    val publishedAt: Long?,
    val durationSec: Long?,
    /** "S2 · E5", "E5", "Trailer" or "Bonus", from the feed. */
    val numbering: String?,
    val notes: String?,
    val link: String?,
    val state: EpisodeState,
    val saved: Boolean,
    val download: DownloadEntity?,
    /** False when no audio address is known (a show not followed, with no cached copy). */
    val playable: Boolean,
    /** The publisher's chapters, from its chapters file or the audio file; empty when it has none. */
    val chapters: List<Chapter> = emptyList(),
    /** The words by which its show skips chapters; null when the show is not followed. */
    val skipRules: List<String>? = null,
    /** From the episode's start to its end. */
    val bookmarks: List<BookmarkEntity> = emptyList(),
    /** What the Mac made of it: a summary, and its ads. */
    val digest: EpisodeDigest? = null,
    /** Whether its feed names a transcript, or the Mac made one. */
    val hasTranscript: Boolean = false,
    /** Who is in it and how to support it: its own, else its show's. */
    val credits: Credits = Credits.NONE,
)

/**
 * The episode page's state: the library's copy of the episode, its show, where
 * it stands, whether it is saved and downloaded. An episode of a show that is
 * not followed (from a playlist or saved elsewhere) shows its cached details.
 * Null while loading; [EpisodeUiState.title] falls back to the GUID.
 */
class EpisodeViewModel(
    private val ref: EpisodeRef,
    library: LibraryRepository,
    listening: ListeningRepository,
    saved: SavedRepository,
    downloads: DownloadRepository,
    chapters: ChaptersRepository,
    bookmarks: BookmarkRepository,
    digests: DigestRepository,
) : ViewModel() {
    init {
        // The chapters file, if the feed names one; the list fills in when it arrives.
        viewModelScope.launch { chapters.ensure(ref) }
    }

    val state: StateFlow<EpisodeUiState?> =
        combine(
            combine(library.observeEpisode(ref), library.observePodcast(ref.podcastId), digests.observe(ref), ::Triple),
            listening.observeProgress(ref),
            saved.isSaved(ref),
            combine(downloads.observe(ref), chapters.observe(ref), bookmarks.observe(ref), ::Triple),
            // What playback would use, and what a playlist or saved entry knows of an
            // episode outside the library: its title, say, even when not its audio.
            flow { emit(listening.playable(ref.podcastId, ref.guid) to listening.cachedDetails(ref)) },
        ) { (episode, podcast, digest), progress, isSaved, (download, chapterList, marks), (playable, cached) ->
            EpisodeUiState(
                ref = ref,
                title = episode?.title ?: cached?.title ?: ref.guid,
                podcastTitle = podcast?.title ?: cached?.podcastTitle,
                followed = podcast != null,
                imageUrl = episode?.imageUrl ?: podcast?.imageUrl,
                publishedAt = episode?.publishedAt ?: cached?.publishedAt,
                durationSec = progress?.durationSec ?: episode?.durationSec ?: cached?.durationSec,
                numbering = episode?.let(::numbering),
                notes = episode?.description,
                link = episode?.link,
                state = EpisodeState.of(progress?.positionSec, progress?.durationSec, progress?.played),
                saved = isSaved,
                download = download,
                playable = playable != null,
                chapters = chapterList.ifEmpty { digest?.chaptersFor(progress?.durationSec).orEmpty() },
                skipRules = podcast?.let { ShowSettings(it).skipChapters },
                bookmarks = marks,
                digest = digest,
                hasTranscript = episode?.transcriptUrl != null || digest?.hasTranscript == true,
                credits = Credits.decode(episode?.creditsJson).orOf(Credits.decode(podcast?.creditsJson)),
            )
        }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    /** They help to decide whether to listen, so they are listed until the audio is known to be another. */
    private fun EpisodeDigest.chaptersFor(playedSec: Long?): List<Chapter> =
        if (playedSec == null || fits(playedSec * 1000)) chapters else emptyList()

    private fun numbering(episode: EpisodeEntity): String? =
        when (episode.episodeType) {
            "trailer" -> "Trailer"
            "bonus" -> "Bonus"
            else -> null
        } ?: listOfNotNull(episode.season?.let { "S$it" }, episode.episode?.let { "E$it" })
            .joinToString(" · ")
            .ifEmpty { null }
}

/** What the episode page can ask for. */
interface EpisodeActions : BookmarkActions {
    /** Plays the episode (or resumes it), from [startAtMs] when given: a timestamp in the notes, or a chapter. */
    fun play(startAtMs: Long? = null)

    fun pause()

    fun setSaved(saved: Boolean)

    fun download()

    /** Cancels a download on its way, or deletes a finished one. */
    fun removeDownload()

    fun playNext()

    fun openShow()

    fun openTranscript()

    /** Changes which chapters the show skips. */
    fun setSkipRules(rules: List<String>)

    /** The full actions sheet (Play last, Add to playlist, Mark played…). */
    fun more()
}

/**
 * An episode's page: artwork and details, Play (or Resume, or Pause while it
 * plays), Save, Download and Play next, then its show notes with working links
 * and timestamps that play from that moment. [playing] is true while this
 * episode is the one playing.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EpisodeScreen(
    state: EpisodeUiState?,
    playing: Boolean,
    actions: EpisodeActions,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Scaffold(
        modifier = modifier,
        contentWindowInsets = WindowInsets(0),
        topBar = {
            TopAppBar(
                title = {},
                navigationIcon = {
                    IconButton(onClick = onBack) {
                        Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                    }
                },
                actions = {
                    if (state != null) {
                        IconButton(onClick = actions::more) {
                            Icon(Icons.Filled.MoreVert, contentDescription = stringResource(R.string.episode_actions))
                        }
                    }
                },
            )
        },
    ) { padding ->
        if (state == null) return@Scaffold
        Column(
            Modifier
                .padding(padding)
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Header(state, actions)
            Controls(state, playing, actions)
            if (state.hasTranscript) {
                OutlinedButton(
                    onClick = actions::openTranscript,
                    contentPadding = ButtonDefaults.ButtonWithIconContentPadding,
                ) {
                    Icon(
                        SonicIcons.Transcript,
                        contentDescription = null,
                        modifier = Modifier.size(ButtonDefaults.IconSize),
                    )
                    Text(stringResource(R.string.transcript), Modifier.padding(start = ButtonDefaults.IconSpacing))
                }
            }
            if (state.credits.people.isNotEmpty()) PeopleRow(state.credits.people)
            if (state.credits.funding.isNotEmpty()) SupportButton(state.credits.funding)
            state.digest?.let { Summary(it) }
            HorizontalDivider()
            if (state.bookmarks.isNotEmpty()) {
                Column {
                    Text(
                        stringResource(R.string.bookmarks),
                        style = MaterialTheme.typography.titleMedium,
                        modifier = Modifier.semantics { heading() },
                    )
                    state.bookmarks.forEach {
                        key(it.id) { BookmarkItem(state.ref, it.id, it.positionSec, it.note, actions) }
                    }
                }
                HorizontalDivider()
            }
            if (state.chapters.isNotEmpty()) {
                Text(
                    stringResource(R.string.chapters),
                    style = MaterialTheme.typography.titleMedium,
                    modifier = Modifier.semantics { heading() },
                )
                // A tap plays the episode from that chapter.
                ChapterList(
                    state.chapters,
                    currentIndex = null,
                    onSelect = { actions.play(it.startMs) },
                    skipRules = state.skipRules,
                    onSkipRules = actions::setSkipRules,
                )
                HorizontalDivider()
            }
            Notes(state, actions)
        }
    }
}

/** What the episode is about, as the Mac made it out; what is worth knowing in it, on a tap. */
@Composable
private fun Summary(digest: EpisodeDigest) {
    val summary = digest.summary ?: return
    var isOpen by rememberSaveable { mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(
            stringResource(R.string.summary),
            style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.semantics { heading() },
        )
        Text(summary, style = MaterialTheme.typography.bodyMedium)
        if (isOpen) {
            digest.points.forEach { point ->
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("•", Modifier.clearAndSetSemantics {}, style = MaterialTheme.typography.bodyMedium)
                    Text(point, style = MaterialTheme.typography.bodyMedium)
                }
            }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            val ads =
                digest.ads.size
                    .takeIf { it > 0 }
                    ?.let { " " + pluralStringResource(R.plurals.summary_ads, it, it) }
            Text(
                stringResource(R.string.summary_source) + ads.orEmpty(),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.weight(1f),
            )
            if (digest.points.isNotEmpty()) {
                TextButton(onClick = { isOpen = !isOpen }) {
                    Text(stringResource(if (isOpen) R.string.summary_less else R.string.summary_more))
                }
            }
        }
    }
}

@Composable
private fun Header(
    state: EpisodeUiState,
    actions: EpisodeActions,
) {
    Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
        Artwork(state.imageUrl, size = 96.dp)
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            state.podcastTitle?.let { show ->
                Text(
                    show,
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.primary,
                    // The show page exists only for followed shows.
                    modifier = if (state.followed) Modifier.clickable(onClick = actions::openShow) else Modifier,
                )
            }
            val details =
                listOfNotNull(
                    Formatting.date(state.publishedAt),
                    Formatting.duration(state.durationSec),
                    state.numbering,
                )
            if (details.isNotEmpty()) {
                Text(
                    details.joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
    Text(state.title, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
    val left =
        when (val episodeState = state.state) {
            is EpisodeState.InProgress -> Formatting.remaining(episodeState.positionSec, state.durationSec)
            EpisodeState.Played -> stringResource(R.string.played)
            EpisodeState.Unplayed -> null
        }
    if (left != null) {
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            StateMarker(state.state)
            Text(left, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** Play (or Resume, Play again, Pause) first, then Save, Download and Play next. */
@Composable
private fun Controls(
    state: EpisodeUiState,
    playing: Boolean,
    actions: EpisodeActions,
) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        val label =
            when {
                playing -> R.string.pause
                state.state is EpisodeState.InProgress -> R.string.resume
                state.state == EpisodeState.Played -> R.string.play_again
                else -> R.string.play
            }
        Button(
            onClick = { if (playing) actions.pause() else actions.play() },
            enabled = state.playable,
            contentPadding = ButtonDefaults.ButtonWithIconContentPadding,
        ) {
            Icon(
                if (playing) SonicIcons.Pause else Icons.Filled.PlayArrow,
                contentDescription = null,
                modifier = Modifier.size(ButtonDefaults.IconSize),
            )
            Text(stringResource(label), Modifier.padding(start = ButtonDefaults.IconSpacing))
        }
        Box(Modifier.weight(1f))
        IconButton(onClick = { actions.setSaved(!state.saved) }) {
            Icon(
                if (state.saved) SonicIcons.Bookmark else SonicIcons.BookmarkBorder,
                contentDescription = stringResource(if (state.saved) R.string.unsave else R.string.save_episode),
                tint =
                    if (state.saved) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        DownloadButton(state, actions)
        IconButton(onClick = actions::playNext, enabled = state.playable) {
            Icon(SonicIcons.PlaylistAdd, contentDescription = stringResource(R.string.play_next))
        }
    }
}

/** Download, its progress while on the way (tap cancels), or a tick once here (tap removes). */
@Composable
private fun DownloadButton(
    state: EpisodeUiState,
    actions: EpisodeActions,
) {
    val download = state.download
    when (download?.state) {
        null, DownloadState.FAILED -> {
            IconButton(onClick = actions::download, enabled = state.playable) {
                Icon(SonicIcons.Download, contentDescription = stringResource(R.string.download))
            }
        }

        DownloadState.QUEUED, DownloadState.DOWNLOADING -> {
            // The progress ring is the picture; the description says what a tap does.
            val cancel = stringResource(R.string.cancel_download)
            IconButton(
                onClick = actions::removeDownload,
                modifier = Modifier.semantics { contentDescription = cancel },
            ) {
                val total = download.bytesTotal
                if (total != null && total > 0) {
                    CircularProgressIndicator(
                        progress = { (download.bytesDone.toFloat() / total).coerceIn(0f, 1f) },
                        modifier = Modifier.size(24.dp),
                    )
                } else {
                    CircularProgressIndicator(Modifier.size(24.dp))
                }
            }
        }

        DownloadState.DONE -> {
            IconButton(onClick = actions::removeDownload) {
                Icon(
                    SonicIcons.DownloadDone,
                    contentDescription = stringResource(R.string.remove_download),
                    tint = MaterialTheme.colorScheme.primary,
                )
            }
        }
    }
}

@Composable
private fun Notes(
    state: EpisodeUiState,
    actions: EpisodeActions,
) {
    val notes = state.notes?.takeIf { it.isNotBlank() }
    if (notes == null) {
        Text(
            stringResource(R.string.no_show_notes),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Start,
        )
        return
    }
    val linkColor = MaterialTheme.colorScheme.primary
    val formatted =
        remember(notes, state.durationSec, linkColor) {
            ShowNotes.format(
                notes,
                state.durationSec,
                TextLinkStyles(SpanStyle(color = linkColor, textDecoration = TextDecoration.Underline)),
                onTimestamp = { actions.play(it * 1000) },
            )
        }
    Text(formatted, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.padding(bottom = 24.dp))
}
