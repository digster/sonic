package io.github.digster.sonic.ui

import android.Manifest
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
import androidx.core.content.FileProvider
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.navigation3.rememberViewModelStoreNavEntryDecorator
import androidx.navigation3.runtime.NavKey
import androidx.navigation3.runtime.entryProvider
import androidx.navigation3.runtime.rememberNavBackStack
import androidx.navigation3.runtime.rememberSaveableStateHolderNavEntryDecorator
import androidx.navigation3.ui.NavDisplay
import io.github.digster.sonic.AppContainer
import io.github.digster.sonic.BuildConfig
import io.github.digster.sonic.R
import io.github.digster.sonic.SonicApplication
import io.github.digster.sonic.core.data.Credits
import io.github.digster.sonic.core.data.PlaylistImportResult
import io.github.digster.sonic.core.data.ShowSettings
import io.github.digster.sonic.core.data.db.BookmarkRow
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.data.download.AutoDownload
import io.github.digster.sonic.core.data.search.TranscriptMoment
import io.github.digster.sonic.core.data.sync.SyncIssue
import io.github.digster.sonic.core.data.transcripts.TranscriptResult
import io.github.digster.sonic.core.data.transcripts.indexAt
import io.github.digster.sonic.core.directory.DirectoryShow
import io.github.digster.sonic.core.directory.SearchInput
import io.github.digster.sonic.core.model.BookmarkedEpisodes
import io.github.digster.sonic.core.model.Clip
import io.github.digster.sonic.core.model.EpisodeFilter
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.SharedEpisode
import io.github.digster.sonic.core.playback.DigestInPlay
import io.github.digster.sonic.core.playback.ExoClipPreview
import io.github.digster.sonic.core.playback.SkipLengths
import io.github.digster.sonic.core.playback.SleepSetting
import io.github.digster.sonic.core.playback.SleepTimer
import io.github.digster.sonic.core.playback.SoundOutput
import io.github.digster.sonic.core.playback.SoundSettings
import io.github.digster.sonic.core.playback.Speakers
import io.github.digster.sonic.core.playback.SystemOutputs
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.refresh.Refresher
import io.github.digster.sonic.search.FollowedShows
import io.github.digster.sonic.sync.SyncStatus
import io.github.digster.sonic.ui.bookmarks.BookmarkActions
import io.github.digster.sonic.ui.bookmarks.BookmarkDialog
import io.github.digster.sonic.ui.bookmarks.BookmarkDraft
import io.github.digster.sonic.ui.bookmarks.BookmarksScreen
import io.github.digster.sonic.ui.bookmarks.summary
import io.github.digster.sonic.ui.clip.ClipActions
import io.github.digster.sonic.ui.clip.ClipDraft
import io.github.digster.sonic.ui.clip.ClipEditor
import io.github.digster.sonic.ui.clip.ClipSheet
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.components.ExportFileType
import io.github.digster.sonic.ui.components.ImportFileTypes
import io.github.digster.sonic.ui.components.SonicIcons
import io.github.digster.sonic.ui.components.rememberFilePicker
import io.github.digster.sonic.ui.components.rememberTextSaver
import io.github.digster.sonic.ui.downloads.DownloadsScreen
import io.github.digster.sonic.ui.episode.EpisodeActionHandler
import io.github.digster.sonic.ui.episode.EpisodeActions
import io.github.digster.sonic.ui.episode.EpisodeActionsSheet
import io.github.digster.sonic.ui.episode.EpisodeScreen
import io.github.digster.sonic.ui.episode.EpisodeTarget
import io.github.digster.sonic.ui.episode.EpisodeViewModel
import io.github.digster.sonic.ui.history.HistoryScreen
import io.github.digster.sonic.ui.home.BackgroundStep
import io.github.digster.sonic.ui.home.HomeScreen
import io.github.digster.sonic.ui.home.HomeViewModel
import io.github.digster.sonic.ui.library.FolderEditorScreen
import io.github.digster.sonic.ui.library.FolderScreen
import io.github.digster.sonic.ui.library.LibraryEvent
import io.github.digster.sonic.ui.library.LibraryListing
import io.github.digster.sonic.ui.library.LibraryScreen
import io.github.digster.sonic.ui.library.LibraryViewModel
import io.github.digster.sonic.ui.library.ShelvedShows
import io.github.digster.sonic.ui.library.lastStarted
import io.github.digster.sonic.ui.library.libraryListings
import io.github.digster.sonic.ui.onboarding.OnboardingActions
import io.github.digster.sonic.ui.onboarding.OnboardingScreen
import io.github.digster.sonic.ui.onboarding.OnboardingViewModel
import io.github.digster.sonic.ui.onboarding.SetupStatus
import io.github.digster.sonic.ui.player.MiniPlayer
import io.github.digster.sonic.ui.player.PlayerActions
import io.github.digster.sonic.ui.player.PlayerScreen
import io.github.digster.sonic.ui.player.SpeakersSheet
import io.github.digster.sonic.ui.playlist.AddToPlaylistDialog
import io.github.digster.sonic.ui.playlist.PlaylistActions
import io.github.digster.sonic.ui.playlist.PlaylistNameDialog
import io.github.digster.sonic.ui.playlist.PlaylistScreen
import io.github.digster.sonic.ui.search.PreviewRequest
import io.github.digster.sonic.ui.search.SearchActions
import io.github.digster.sonic.ui.search.SearchPlace
import io.github.digster.sonic.ui.search.SearchScope
import io.github.digster.sonic.ui.search.SearchScreen
import io.github.digster.sonic.ui.search.SearchViewModel
import io.github.digster.sonic.ui.search.ShowPreviewScreen
import io.github.digster.sonic.ui.search.ShowPreviewViewModel
import io.github.digster.sonic.ui.settings.SettingsActions
import io.github.digster.sonic.ui.settings.SettingsScreen
import io.github.digster.sonic.ui.settings.SettingsStatus
import io.github.digster.sonic.ui.show.RecommendedScreen
import io.github.digster.sonic.ui.show.RecommendedViewModel
import io.github.digster.sonic.ui.show.ShowScreen
import io.github.digster.sonic.ui.show.ShowViewModel
import io.github.digster.sonic.ui.stats.StatsScreen
import io.github.digster.sonic.ui.sync.DriveSyncActions
import io.github.digster.sonic.ui.sync.DriveSyncSection
import io.github.digster.sonic.ui.sync.FirstMergeDialog
import io.github.digster.sonic.ui.sync.driveAttention
import io.github.digster.sonic.ui.theme.Look
import io.github.digster.sonic.ui.transcript.TranscriptScreen
import io.github.digster.sonic.ui.transcript.TranscriptViewModel
import io.github.digster.sonic.ui.upnext.UpNextScreen
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import java.io.File
import java.io.IOException
import java.time.LocalDate
import java.time.ZoneId

/** Where the app can be. Keys are saved across process death, so they are serializable. */
@Serializable
data object HomeKey : NavKey

@Serializable
data object LibraryKey : NavKey

@Serializable
data object PlayerKey : NavKey

@Serializable
data object UpNextKey : NavKey

@Serializable
data object DownloadsKey : NavKey

@Serializable
data object SearchKey : NavKey

/** A show found by search, previewed from its feed before it is followed. */
@Serializable
data class ShowPreviewKey(
    val feedUrl: String,
    val title: String? = null,
    val author: String? = null,
    val artworkUrl: String? = null,
    val genre: String? = null,
) : NavKey

@Serializable
data object SettingsKey : NavKey

@Serializable
data object HistoryKey : NavKey

@Serializable
data object StatsKey : NavKey

@Serializable
data object BookmarksKey : NavKey

@Serializable
data class EpisodeKey(
    val podcastId: String,
    val guid: String,
) : NavKey

@Serializable
data class TranscriptKey(
    val podcastId: String,
    val guid: String,
    val title: String,
    /** The paragraph that search found, if that is what led here. */
    val paragraph: Int? = null,
) : NavKey

@Serializable
data class PlaylistKey(
    val playlistId: String,
) : NavKey

/** The shows that a show recommends. */
@Serializable
data class RecommendedKey(
    val podcastId: String,
) : NavKey

/** A folder of shows, by its name. */
@Serializable
data class FolderKey(
    val name: String,
) : NavKey

/** The folder editor: for the folder called [original], or a new one, started with the show [adding]. */
@Serializable
data class FolderEditKey(
    val original: String? = null,
    val adding: String? = null,
) : NavKey

@Serializable
data class ShowKey(
    val podcastId: String,
) : NavKey

/**
 * Saves a set of show ids (Home's open groups) as a list, which a Bundle can
 * hold; a Set cannot be saved as it is.
 */
private val ShowIdSetSaver =
    Saver<MutableState<Set<String>>, ArrayList<String>>(
        save = { ArrayList(it.value) },
        restore = { mutableStateOf(it.toSet()) },
    )

private data class Tab(
    val key: NavKey,
    val label: Int,
    val icon: ImageVector,
)

private val tabs =
    listOf(
        Tab(HomeKey, R.string.nav_home, Icons.Filled.Home),
        Tab(LibraryKey, R.string.nav_library, Icons.AutoMirrored.Filled.List),
        Tab(SearchKey, R.string.nav_search, Icons.Filled.Search),
        Tab(DownloadsKey, R.string.nav_downloads, SonicIcons.Download),
    )

/**
 * The app: the first-run steps until they are done (or skipped), then the shell.
 * Nothing shows for the moment it takes to read which, so neither flashes.
 */
@Composable
fun SonicApp(
    /** Shows to open, from tapped new-episode notifications. */
    openShow: Flow<String> = emptyFlow(),
    container: AppContainer = (LocalContext.current.applicationContext as SonicApplication).container,
) {
    val onboardingDone by remember(container) { container.settings.onboardingDone }
        .collectAsStateWithLifecycle(initialValue = null)
    // The first merge with a Drive that has a library waits for the owner, wherever they connected from.
    val sync by remember(container) { container.sync.status }.collectAsStateWithLifecycle(initialValue = SyncStatus())
    sync.firstMerge?.let { report ->
        FirstMergeDialog(
            report,
            onMerge = container.sync::confirmFirstMerge,
            onCancel = container.sync::cancelFirstMerge,
        )
    }
    when (onboardingDone) {
        null -> {
            // still reading the setting: show nothing rather than flash the wrong start
        }

        false -> {
            OnboardingRoute(container)
        }

        true -> {
            SonicShell(openShow, container)
        }
    }
}

/** The app shell: tabs along the bottom (one thumb on the phone), screens above. */
@Composable
private fun SonicShell(
    openShow: Flow<String>,
    container: AppContainer,
) {
    val backStack = rememberNavBackStack(HomeKey)
    LaunchedEffect(openShow) {
        openShow.collect { podcastId ->
            // A notification's show opens over Home, so Back leads to what is new.
            backStack.clear()
            backStack.add(HomeKey)
            backStack.add(ShowKey(podcastId))
        }
    }
    AskForNotificationsOnce(container)
    val root = backStack.firstOrNull()
    val playerState by container.player.state.collectAsStateWithLifecycle()
    val sleep by SleepTimer.setting.collectAsStateWithLifecycle()
    val actions = remember(container) { ConnectionActions(container) }
    // App-wide messages ("Will play next") sit above the mini player and tabs.
    val snackbar = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val resources = LocalResources.current
    // The episode whose actions sheet is open, if any; then the one being added to a playlist.
    var sheetFor by remember { mutableStateOf<EpisodeTarget?>(null) }
    var pickPlaylistFor by remember { mutableStateOf<EpisodeTarget?>(null) }
    var newPlaylistFor by remember { mutableStateOf<EpisodeTarget?>(null) }
    // Where the sound comes out, and whether the list of speakers is open.
    val output by container.speakers.output.collectAsStateWithLifecycle()
    val canCast by container.speakers.isAvailable.collectAsStateWithLifecycle()
    var choosingOutput by rememberSaveable { mutableStateOf(false) }
    // The bookmark being made or changed, whichever screen that started on.
    var bookmarkDraft by rememberSaveable(stateSaver = BookmarkDraft.Saver) { mutableStateOf(null) }
    // The clip being made to share.
    var clipDraft by rememberSaveable(stateSaver = ClipDraft.Saver) { mutableStateOf(null) }
    val bookmarkActions = remember(container) { AppBookmarkActions(container, edit = { bookmarkDraft = it }) }
    // Home's open show groups. Kept here, above the tabs: leaving Home clears its
    // entry's own state, and the groups should stay as they were left.
    var homeExpanded by rememberSaveable(saver = ShowIdSetSaver) { mutableStateOf(emptySet<String>()) }
    // What Search is at, kept here for the same reason: switching tabs keeps the search.
    val search = rememberSaveable(saver = SearchPlace.Saver) { SearchPlace() }
    // The playing episode's chapters and the skip lengths, for the player screen.
    val digestInPlay by DigestInPlay.state.collectAsStateWithLifecycle()
    val digest = digestInPlay.takeIf { it.episode == playerState.episode } ?: DigestInPlay.State()
    val publishersChapters by remember(container, playerState.episode) {
        playerState.episode?.let(container.chapters::observe) ?: flowOf(emptyList())
    }.collectAsStateWithLifecycle(initialValue = emptyList())
    val playingChapters = publishersChapters.ifEmpty { digest.chapters }
    // The words by which the playing show skips chapters; null while it is not followed.
    val playingSkipRules by remember(container, playerState.episode) {
        playerState.episode?.let { ref ->
            container.library.observePodcast(ref.podcastId).map { it?.let(::ShowSettings)?.skipChapters }
        } ?: flowOf(null)
    }.collectAsStateWithLifecycle(initialValue = null)
    val hasTranscript by remember(container, playerState.episode) {
        playerState.episode?.let(container.transcripts::isAvailable) ?: flowOf(false)
    }.collectAsStateWithLifecycle(initialValue = false)
    val skipLengths by remember(container) {
        container.settings.settings.map { SkipLengths(it.skipBackSec, it.skipForwardSec) }
    }.collectAsStateWithLifecycle(initialValue = SkipLengths())
    val sound by remember(container) { container.settings.settings.map { it.sound } }
        .collectAsStateWithLifecycle(initialValue = SoundSettings())
    val skipAds by remember(container) { container.settings.settings.map { it.skipAds } }
        .collectAsStateWithLifecycle(initialValue = false)
    // Any episode row, the player's title, a saved or downloaded episode: all open its page.
    val openEpisode: (EpisodeRef) -> Unit = { backStack.add(EpisodeKey(it.podcastId, it.guid)) }
    // The activity: the system's share sheet opens over it.
    val context = LocalContext.current
    val episodeActions =
        remember(container, resources, context) {
            AppEpisodeActions(
                container,
                notify = { message, args ->
                    scope.launch {
                        snackbar.currentSnackbarData?.dismiss()
                        snackbar.showSnackbar(resources.getString(message, *args.toTypedArray()))
                    }
                },
                openPlaylistPicker = { pickPlaylistFor = it },
                context = context,
            )
        }
    Scaffold(
        snackbarHost = { SnackbarHost(snackbar) },
        bottomBar = {
            // The full player covers the tabs; elsewhere the mini player sits above them.
            if (backStack.lastOrNull() == PlayerKey) return@Scaffold
            Column {
                if (playerState.episode != null) {
                    MiniPlayer(
                        playerState,
                        onTogglePlayPause = actions::togglePlayPause,
                        onOpen = { backStack.add(PlayerKey) },
                        speaker = (output as? SoundOutput.On)?.speaker?.name,
                    )
                }
                NavigationBar {
                    tabs.forEach { tab ->
                        NavigationBarItem(
                            selected = root == tab.key,
                            onClick = {
                                // A tab starts its own stack; tapping the current tab returns to its top.
                                backStack.clear()
                                backStack.add(tab.key)
                            },
                            icon = { Icon(tab.icon, contentDescription = null) },
                            label = { Text(stringResource(tab.label)) },
                        )
                    }
                }
            }
        },
    ) { padding ->
        NavDisplay(
            backStack = backStack,
            onBack = { if (backStack.size > 1) backStack.removeLastOrNull() },
            // The bars are dealt with here. Saying so (consume) keeps every screen's own top
            // bar from leaving room for the status bar again; what remains is the keyboard's.
            modifier = Modifier.padding(padding).consumeWindowInsets(padding).imePadding(),
            entryDecorators =
                listOf(
                    rememberSaveableStateHolderNavEntryDecorator(),
                    rememberViewModelStoreNavEntryDecorator(),
                ),
            entryProvider =
                entryProvider {
                    entry<HomeKey> {
                        HomeRoute(
                            container,
                            onOpenEpisode = openEpisode,
                            onEpisodeMore = { sheetFor = it },
                            onOpenSettings = { backStack.add(SettingsKey) },
                            onOpenHistory = { backStack.add(HistoryKey) },
                            expandedShows = homeExpanded,
                            onToggleShow = { id ->
                                homeExpanded = if (id in homeExpanded) homeExpanded - id else homeExpanded + id
                            },
                            onOpenShow = { backStack.add(ShowKey(it)) },
                        )
                    }
                    entry<DownloadsKey> {
                        DownloadsRoute(container, onOpenEpisode = openEpisode, onEpisodeMore = { sheetFor = it })
                    }
                    entry<SearchKey> {
                        SearchRoute(
                            container,
                            search,
                            onOpenShow = { backStack.add(ShowKey(it)) },
                            onPreview = { backStack.add(it) },
                            onOpenEpisode = openEpisode,
                            onEpisodeMore = { sheetFor = it },
                            onOpenMoment = {
                                backStack.add(
                                    TranscriptKey(it.ref.podcastId, it.ref.guid, it.title.orEmpty(), it.index),
                                )
                            },
                            snackbar = snackbar,
                        )
                    }
                    entry<ShowPreviewKey> { key ->
                        ShowPreviewRoute(
                            container,
                            key,
                            onBack = { backStack.removeLastOrNull() },
                            onOpenShow = { backStack.add(ShowKey(it)) },
                        )
                    }
                    entry<EpisodeKey> { key ->
                        EpisodeRoute(
                            container,
                            EpisodeRef(key.podcastId, key.guid),
                            bookmarkActions,
                            onBack = { backStack.removeLastOrNull() },
                            onOpenShow = { backStack.add(ShowKey(it)) },
                            onMore = { sheetFor = it },
                            onOpenTranscript = { backStack.add(TranscriptKey(key.podcastId, key.guid, it)) },
                        )
                    }
                    entry<SettingsKey> { SettingsRoute(container, onBack = { backStack.removeLastOrNull() }) }
                    entry<HistoryKey> {
                        HistoryRoute(
                            container,
                            onBack = { backStack.removeLastOrNull() },
                            onOpenEpisode = openEpisode,
                            onEpisodeMore = { sheetFor = it },
                            onOpenStats = { backStack.add(StatsKey) },
                        )
                    }
                    entry<StatsKey> {
                        val heard by remember(container) { container.listening.observeHeard() }
                            .collectAsStateWithLifecycle(initialValue = null)
                        StatsScreen(
                            heard,
                            onBack = { backStack.removeLastOrNull() },
                            onOpenShow = { backStack.add(ShowKey(it)) },
                        )
                    }
                    entry<BookmarksKey> {
                        BookmarksRoute(
                            container,
                            bookmarkActions,
                            onBack = { backStack.removeLastOrNull() },
                            onOpenEpisode = openEpisode,
                            notify = episodeActions.notify,
                        )
                    }
                    entry<PlayerKey> {
                        PlayerScreen(
                            playerState,
                            sleep,
                            actions,
                            onClose = { backStack.removeLastOrNull() },
                            onOpenUpNext = { backStack.add(UpNextKey) },
                            onOpenEpisode = { playerState.episode?.let { openEpisode(it) } },
                            chapters = playingChapters,
                            skipRules = playingSkipRules,
                            onSkipRules = { rules ->
                                playerState.episode?.podcastId?.let { show ->
                                    container.scope.launch { container.library.setSkipChapters(show, rules) }
                                }
                            },
                            skipLengths = skipLengths,
                            sound = sound,
                            onSound = { container.scope.launch { container.settings.setSound(it) } },
                            skipAds = skipAds,
                            onSkipAds = { container.scope.launch { container.settings.setSkipAds(it) } },
                            digest = digest,
                            onOpenTranscript =
                                playerState.episode?.takeIf { hasTranscript }?.let { ref ->
                                    {
                                        backStack.add(
                                            TranscriptKey(ref.podcastId, ref.guid, playerState.title.orEmpty()),
                                        )
                                    }
                                },
                            onBookmark = { ref, positionSec -> bookmarkDraft = BookmarkDraft(ref, positionSec) },
                            onShare = episodeActions::share,
                            onClip = { positionSec ->
                                playerState.episode?.let { ref ->
                                    clipDraft =
                                        ClipDraft(
                                            ref,
                                            playerState.title,
                                            positionSec,
                                            playerState.durationMs?.div(1000),
                                        )
                                }
                            },
                            output = output,
                            onChooseOutput =
                                if (canCast) {
                                    { if (!SystemOutputs.show(context)) choosingOutput = true }
                                } else {
                                    null
                                },
                        )
                    }
                    entry<UpNextKey> { UpNextRoute(container, onBack = { backStack.removeLastOrNull() }) }
                    entry<LibraryKey> {
                        LibraryRoute(
                            container,
                            onOpenShow = { backStack.add(ShowKey(it)) },
                            onOpenPlaylist = { backStack.add(PlaylistKey(it)) },
                            onOpenFolder = { backStack.add(FolderKey(it)) },
                            onNewFolder = { backStack.add(FolderEditKey()) },
                            onOpenBookmarks = { backStack.add(BookmarksKey) },
                            onOpenEpisode = openEpisode,
                            onEpisodeMore = { sheetFor = it },
                            onSearchDirectory = { text ->
                                search.text = text
                                // Among the directory's shows, which is what was asked for.
                                search.scope = SearchScope.SHOWS
                                backStack.clear()
                                backStack.add(SearchKey)
                            },
                        )
                    }
                    entry<FolderKey> { key ->
                        FolderRoute(
                            container,
                            key.name,
                            // The page closes itself once its folder is gone, which can be while it
                            // is already making way for another (a rename): only its own turn counts.
                            onBack = { if (backStack.lastOrNull() == key) backStack.removeLastOrNull() },
                            onOpenShow = { backStack.add(ShowKey(it)) },
                            onEdit = { backStack.add(FolderEditKey(original = key.name)) },
                        )
                    }
                    entry<FolderEditKey> { key ->
                        FolderEditRoute(
                            container,
                            key,
                            onClose = { backStack.removeLastOrNull() },
                            onSaved = { name ->
                                backStack.removeLastOrNull()
                                // The page of a folder that has another name now is that name's.
                                if (backStack.lastOrNull() == key.original?.let(::FolderKey)) {
                                    backStack[backStack.lastIndex] = FolderKey(name)
                                }
                            },
                        )
                    }
                    entry<TranscriptKey> { key ->
                        TranscriptRoute(container, key, onBack = { backStack.removeLastOrNull() })
                    }
                    entry<PlaylistKey> { key ->
                        PlaylistRoute(
                            container,
                            key.playlistId,
                            onBack = { backStack.removeLastOrNull() },
                            onOpenEpisode = openEpisode,
                        )
                    }
                    entry<ShowKey> { key ->
                        ShowRoute(
                            container,
                            key.podcastId,
                            onBack = { backStack.removeLastOrNull() },
                            onOpenEpisode = openEpisode,
                            onEpisodeMore = { sheetFor = it },
                            onNewFolder = { backStack.add(FolderEditKey(adding = key.podcastId)) },
                            onOpenRecommended = { backStack.add(RecommendedKey(key.podcastId)) },
                        )
                    }
                    entry<RecommendedKey> { key ->
                        RecommendedRoute(
                            container,
                            key.podcastId,
                            onBack = { backStack.removeLastOrNull() },
                            onOpenShow = { backStack.add(ShowKey(it)) },
                            onPreview = { backStack.add(it) },
                        )
                    }
                },
        )
    }
    sheetFor?.let { target ->
        val download by remember(target.ref) { container.downloadRepository.observe(target.ref) }
            .collectAsStateWithLifecycle(initialValue = null)
        val saved by remember(target.ref) {
            container.saved.isSaved(target.ref)
        }.collectAsStateWithLifecycle(initialValue = false)
        EpisodeActionsSheet(target, episodeActions, onDismiss = { sheetFor = null }, download = download, saved = saved)
    }
    pickPlaylistFor?.let { target ->
        val playlists by remember(container) { container.playlists.observeAll() }
            .collectAsStateWithLifecycle(initialValue = emptyList())
        AddToPlaylistDialog(
            playlists = playlists,
            onPick = { playlist ->
                pickPlaylistFor = null
                episodeActions.addTo(playlist.id, playlist.name, target.ref)
            },
            onNew = {
                pickPlaylistFor = null
                newPlaylistFor = target
            },
            onDismiss = { pickPlaylistFor = null },
        )
    }
    clipDraft?.let { draft -> ClipRoute(container, draft, onDismiss = { clipDraft = null }) }
    if (choosingOutput) SpeakersRoute(container.speakers, output, onDismiss = { choosingOutput = false })
    bookmarkDraft?.let { draft ->
        BookmarkDialog(
            draft,
            onSave = { note ->
                bookmarkDraft = null
                episodeActions.saveBookmark(draft, note)
            },
            onRemove = {
                bookmarkDraft = null
                draft.id?.let { container.scope.launch { container.bookmarks.remove(it) } }
            },
            onDismiss = { bookmarkDraft = null },
        )
    }
    newPlaylistFor?.let { target ->
        PlaylistNameDialog(
            title = stringResource(R.string.new_playlist),
            confirmLabel = stringResource(R.string.create),
            onConfirm = { name ->
                newPlaylistFor = null
                episodeActions.addToNewPlaylist(name, target.ref)
            },
            onDismiss = { newPlaylistFor = null },
        )
    }
}

/** The clip sheet, wired to what cuts clips; sharing opens Android's own list of apps. */
@Composable
private fun ClipRoute(
    container: AppContainer,
    draft: ClipDraft,
    onDismiss: () -> Unit,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val preview = remember(context) { ExoClipPreview(context) }
    var kept by rememberSaveable(draft) {
        val clip = Clip.proposed(draft.momentSec, draft.durationSec)
        mutableStateOf(clip.startSec to clip.endSec)
    }
    val editor =
        remember(draft) {
            ClipEditor(
                draft,
                Clip(kept.first, kept.second),
                make = { clip ->
                    val episode =
                        container.listening.playable(draft.ref.podcastId, draft.ref.guid)
                            ?: throw IOException("the episode has no audio")
                    container.clips.make(episode.audioUrl, clip, draft.title)
                },
                preview,
                scope,
            )
        }
    SideEffect { kept = editor.clip.startSec to editor.clip.endSec }
    DisposableEffect(editor) { onDispose(editor::stop) }
    val isListening by preview.isPlaying.collectAsStateWithLifecycle()
    ClipSheet(
        draft,
        editor.clip,
        editor.isMaking,
        isListening,
        editor.hasFailed,
        object : ClipActions {
            override fun startAt(sec: Long) = editor.startAt(sec)

            override fun endAt(sec: Long) = editor.endAt(sec)

            override fun listen() {
                // On this phone the clip takes the sound over; an episode on a speaker would talk on.
                if (container.player.state.value.isPlaying) container.player.togglePlayPause()
                editor.listen()
            }

            override fun share() =
                editor.share { file ->
                    scope.launch {
                        val about = container.listening.shared(draft.ref, editor.clip.startSec)
                        context.startActivity(Intent.createChooser(clipIntent(context, file, about), null))
                        onDismiss()
                    }
                }
        },
        onDismiss,
    )
}

/** The clip for another app, which may read this one file; with it, what it is from. */
private fun clipIntent(
    context: Context,
    file: File,
    about: SharedEpisode?,
): Intent {
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.clips", file)
    return Intent(Intent.ACTION_SEND)
        .setType("audio/mp4")
        .putExtra(Intent.EXTRA_STREAM, uri)
        .putExtra(Intent.EXTRA_TEXT, about?.message)
        .putExtra(Intent.EXTRA_SUBJECT, about?.text)
        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        .apply { clipData = ClipData.newUri(context.contentResolver, file.name, uri) }
}

/** The list of speakers. It closes itself once the speaker that was chosen in it plays. */
@Composable
private fun SpeakersRoute(
    speakers: Speakers,
    output: SoundOutput,
    onDismiss: () -> Unit,
) {
    // Speakers are looked for while this is on screen.
    val devices by speakers.found.collectAsStateWithLifecycle(initialValue = emptyList())
    var hasChosen by rememberSaveable { mutableStateOf(false) }
    val currentOnDismiss by rememberUpdatedState(onDismiss)
    LaunchedEffect(output) { if (hasChosen && output is SoundOutput.On) currentOnDismiss() }
    SpeakersSheet(
        output,
        devices,
        onPhone = {
            if (output !is SoundOutput.Phone) speakers.disconnect(goesOn = true)
            onDismiss()
        },
        onDevice = {
            hasChosen = true
            speakers.connect(it.id)
        },
        onDismiss = onDismiss,
    )
}

@Composable
private fun PlaylistRoute(
    container: AppContainer,
    playlistId: String,
    onBack: () -> Unit,
    onOpenEpisode: (EpisodeRef) -> Unit,
) {
    val playlist by remember(playlistId) { container.playlists.observe(playlistId) }
        .collectAsStateWithLifecycle(initialValue = null)
    val items by remember(playlistId) { container.playlists.observeItems(playlistId) }
        .collectAsStateWithLifecycle(initialValue = null)
    val currentOnBack by rememberUpdatedState(onBack)
    val currentOnOpen by rememberUpdatedState(onOpenEpisode)
    val actions =
        remember(container, playlistId) {
            object : PlaylistActions {
                override fun play(
                    first: EpisodeRef,
                    following: List<EpisodeRef>,
                ) {
                    container.player.play(first)
                    container.scope.launch { container.queue.playNextAll(following) }
                }

                override fun pause() = container.player.togglePlayPause()

                override fun open(ref: EpisodeRef) = currentOnOpen(ref)

                override fun remove(ref: EpisodeRef) {
                    container.scope.launch { container.playlists.remove(playlistId, ref) }
                }

                override fun reorder(order: List<EpisodeRef>) {
                    container.scope.launch { container.playlists.reorder(playlistId, order) }
                }

                override fun rename(name: String) {
                    container.scope.launch { container.playlists.rename(playlistId, name) }
                }

                override fun delete() {
                    container.scope.launch { container.playlists.delete(playlistId) }
                    currentOnBack()
                }
            }
        }
    PlaylistScreen(playlist, items, actions, onBack = onBack, nowPlaying = rememberNowPlaying(container))
}

@Composable
private fun DownloadsRoute(
    container: AppContainer,
    onOpenEpisode: (EpisodeRef) -> Unit,
    onEpisodeMore: (EpisodeTarget) -> Unit,
) {
    val nowPlaying = rememberNowPlaying(container)
    val rows by remember(container) { container.downloadRepository.observeRows() }
        .collectAsStateWithLifecycle(initialValue = null)
    val bytes by remember(container) { container.downloadRepository.observeBytesOnDisk() }
        .collectAsStateWithLifecycle(initialValue = 0L)
    val settings by remember(container) { container.settings.settings }.collectAsStateWithLifecycle(initialValue = null)
    DownloadsScreen(
        rows = rows,
        bytesOnDisk = bytes,
        wifiOnly = settings?.wifiOnly ?: true,
        onOpen = { onOpenEpisode(EpisodeRef(it.podcastId, it.guid)) },
        onPlay = { container.playOrPause(EpisodeRef(it.podcastId, it.guid)) },
        nowPlaying = nowPlaying,
        onMore = { row ->
            onEpisodeMore(EpisodeTarget(EpisodeRef(row.podcastId, row.guid), row.title ?: row.guid, row.played == true))
        },
    )
}

@Composable
private fun SearchRoute(
    container: AppContainer,
    place: SearchPlace,
    onOpenShow: (String) -> Unit,
    onPreview: (ShowPreviewKey) -> Unit,
    onOpenEpisode: (EpisodeRef) -> Unit,
    onEpisodeMore: (EpisodeTarget) -> Unit,
    onOpenMoment: (TranscriptMoment) -> Unit,
    snackbar: SnackbarHostState,
) {
    val viewModel =
        viewModel {
            SearchViewModel(
                container.search,
                initialText = place.text,
                library = container.librarySearch()::find,
                recent = container.settings.recentSearches,
                initialFilter = place.filter,
            )
        }
    val state by viewModel.state.collectAsStateWithLifecycle()
    val failed = stringResource(R.string.search_follow_failed)
    LaunchedEffect(container) {
        container.search.failures.collect { reason ->
            snackbar.currentSnackbarData?.dismiss()
            snackbar.showSnackbar(String.format(failed, reason))
        }
    }
    val currentState by rememberUpdatedState(state)
    val actions =
        remember(viewModel, place) {
            object : SearchActions {
                /** A search counts as made once it is asked for or one of its results is used; a pasted link never does. */
                private fun remember() {
                    if (SearchInput.classify(place.text) !is SearchInput.Terms) return
                    val text = place.text
                    container.scope.launch { container.settings.addRecentSearch(text) }
                }

                private fun using(then: () -> Unit) {
                    remember()
                    then()
                }

                override fun query(text: String) {
                    // An emptied field starts over, with everything listed.
                    if (text.isBlank()) {
                        show(SearchScope.ALL)
                        filter(EpisodeFilter.NONE)
                    }
                    place.text = text
                    viewModel.query(text)
                }

                override fun submit() = using(viewModel::submit)

                override fun retry() = viewModel.retry()

                override fun show(scope: SearchScope) {
                    place.scope = scope
                }

                override fun filter(filter: EpisodeFilter) {
                    place.filter = filter
                    viewModel.filter(filter)
                }

                override fun follow(feedUrl: String) = using { viewModel.follow(feedUrl) }

                override fun open(show: DirectoryShow) =
                    using {
                        val followed = currentState.followed.podcastId(show.feedUrl)
                        if (followed != null) {
                            onOpenShow(followed)
                        } else {
                            onPreview(
                                ShowPreviewKey(show.feedUrl, show.title, show.author, show.artworkUrl, show.genre),
                            )
                        }
                    }

                override fun preview(feedUrl: String) = onPreview(ShowPreviewKey(feedUrl))

                override fun openShow(podcastId: String) = using { onOpenShow(podcastId) }

                override fun openEpisode(episode: EpisodeRow) =
                    using { onOpenEpisode(EpisodeRef(episode.podcastId, episode.guid)) }

                override fun playEpisode(episode: EpisodeRow) =
                    using { container.playOrPause(EpisodeRef(episode.podcastId, episode.guid)) }

                override fun moreOf(episode: EpisodeRow) =
                    onEpisodeMore(
                        EpisodeTarget(
                            EpisodeRef(episode.podcastId, episode.guid),
                            episode.title ?: episode.guid,
                            episode.played == true,
                        ),
                    )

                override fun play(bookmark: BookmarkRow) =
                    using {
                        container.player.play(
                            EpisodeRef(bookmark.podcastId, bookmark.guid),
                            bookmark.positionSec * 1000,
                        )
                    }

                override fun open(moment: TranscriptMoment) = using { onOpenMoment(moment) }

                override fun repeat(recent: String) {
                    query(recent)
                    submit()
                }

                override fun forget(recent: String) {
                    container.scope.launch { container.settings.removeRecentSearch(recent) }
                }

                override fun forgetAll() {
                    container.scope.launch { container.settings.clearRecentSearches() }
                }
            }
        }
    SearchScreen(place, state, actions, nowPlaying = rememberNowPlaying(container))
}

@Composable
private fun ShowPreviewRoute(
    container: AppContainer,
    key: ShowPreviewKey,
    onBack: () -> Unit,
    onOpenShow: (String) -> Unit,
) {
    val request = PreviewRequest(key.feedUrl, key.title, key.author, key.artworkUrl, key.genre)
    val viewModel = viewModel { ShowPreviewViewModel(request, container.library::preview, container.search) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    ShowPreviewScreen(
        request,
        state,
        onBack = onBack,
        onFollow = viewModel::follow,
        onOpenShow = onOpenShow,
        onRetry = viewModel::load,
    )
}

@Composable
private fun SettingsRoute(
    container: AppContainer,
    onBack: () -> Unit,
) {
    val settings by remember(container) { container.settings.settings }.collectAsStateWithLifecycle(initialValue = null)
    val lastRefreshAt by remember(container) { container.settings.lastRefreshAt }
        .collectAsStateWithLifecycle(initialValue = null)
    val asked by remember(container) { container.settings.notificationPermissionAsked }
        .collectAsStateWithLifecycle(initialValue = false)
    val context = LocalContext.current
    val activity = LocalActivity.current
    val refreshing by container.refresher.refreshing.collectAsStateWithLifecycle()
    val access = container.backgroundAccess
    val samsung = remember(access) { access.hasSamsungSleepingApps() }
    // Checked again on every return to the screen: the listener may have changed them in system settings.
    var notificationsAllowed by remember { mutableStateOf(container.notifier.canNotify()) }
    var unrestricted by remember { mutableStateOf(access.isUnrestricted()) }
    LifecycleResumeEffect(container) {
        notificationsAllowed = container.notifier.canNotify()
        unrestricted = access.isUnrestricted()
        onPauseOrDispose {}
    }
    val permission =
        rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            notificationsAllowed = container.notifier.canNotify()
            if (granted) container.scope.launch { container.settings.setNotifyNewEpisodes(true) }
        }

    // Android shows its permission dialog until the listener has refused twice; after
    // that only the system's settings page for Sonic can turn notifications on.
    fun requestNotifications() {
        val canAsk =
            !asked || activity?.shouldShowRequestPermissionRationale(Manifest.permission.POST_NOTIFICATIONS) == true
        if (canAsk) {
            container.scope.launch { container.settings.setNotificationPermissionAsked() }
            permission.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            context.startActivity(
                Intent(
                    Settings.ACTION_APP_NOTIFICATION_SETTINGS,
                ).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName),
            )
        }
    }
    val actions =
        object : SettingsActions {
            override fun setWifiOnly(value: Boolean) {
                container.scope.launch { container.settings.setWifiOnly(value) }
            }

            override fun setAutoDownload(value: AutoDownload) {
                container.scope.launch { container.settings.setAutoDownload(value) }
            }

            override fun setRemoveAfterPlaying(value: Boolean) {
                container.scope.launch { container.settings.setRemoveAfterPlaying(value) }
            }

            override fun setRefreshInterval(minutes: Int) {
                container.scope.launch { container.settings.setRefreshIntervalMinutes(minutes) }
            }

            override fun refreshNow() {
                container.scope.launch { container.refresher.refreshAll(Refresher.Trigger.ON_DEMAND) }
            }

            override fun setKeepAwake(on: Boolean) =
                access.open(context, if (on) access.askUnrestricted() else access.batterySettings())

            override fun setSkipBack(seconds: Int) {
                container.scope.launch { container.settings.setSkipBack(seconds) }
            }

            override fun setSkipForward(seconds: Int) {
                container.scope.launch { container.settings.setSkipForward(seconds) }
            }

            override fun setSound(sound: SoundSettings) {
                container.scope.launch { container.settings.setSound(sound) }
            }

            override fun setSkipAds(value: Boolean) {
                container.scope.launch { container.settings.setSkipAds(value) }
            }

            override fun openSamsungSleepingApps() {
                container.scope.launch { container.settings.setSamsungStepDone() }
                access.open(context, access.samsungNeverSleeping())
            }

            override fun setLook(look: Look) {
                container.scope.launch { container.settings.setLook(look) }
            }

            override fun setNotifyNewEpisodes(value: Boolean) {
                container.scope.launch { container.settings.setNotifyNewEpisodes(value) }
            }

            override fun allowNotifications() = requestNotifications()
        }
    val syncStatus by remember(
        container,
    ) { container.sync.status }.collectAsStateWithLifecycle(initialValue = SyncStatus())
    val driveActions = rememberDriveSyncActions(container)
    SettingsScreen(
        settings = settings,
        status = SettingsStatus(lastRefreshAt, refreshing, notificationsAllowed, unrestricted, samsung),
        version = BuildConfig.VERSION_NAME,
        actions = actions,
        onBack = onBack,
        driveSection = { DriveSyncSection(syncStatus, driveActions) },
    )
}

/**
 * Drive sync's actions for a screen. Connecting may need Google's own screen
 * (choosing the account, agreeing to the access); its answer goes back to the
 * coordinator, which carries on in the app's scope.
 */
@Composable
private fun rememberDriveSyncActions(container: AppContainer): DriveSyncActions {
    val sync = container.sync
    val scope = rememberCoroutineScope()
    val consent =
        rememberLauncherForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) { result ->
            sync.consentResult(result.data)
        }
    return remember(sync, consent) {
        object : DriveSyncActions {
            override fun connect() {
                scope.launch {
                    sync.connect()?.let { consent.launch(IntentSenderRequest.Builder(it).build()) }
                }
            }

            override fun syncNow() = sync.syncNow()

            override fun disconnect() = sync.disconnect()

            override fun confirmFirstMerge() = sync.confirmFirstMerge()

            override fun cancelFirstMerge() = sync.cancelFirstMerge()

            override fun resolve(
                issue: SyncIssue,
                accept: Boolean,
            ) = sync.resolve(issue, accept)
        }
    }
}

@Composable
private fun HomeRoute(
    container: AppContainer,
    onOpenEpisode: (EpisodeRef) -> Unit,
    onEpisodeMore: (EpisodeTarget) -> Unit,
    onOpenSettings: () -> Unit,
    onOpenHistory: () -> Unit,
    expandedShows: Set<String>,
    onToggleShow: (String) -> Unit,
    onOpenShow: (String) -> Unit,
) {
    val viewModel = viewModel { HomeViewModel(container.library) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    val refreshing by container.refresher.refreshing.collectAsStateWithLifecycle()
    val step = rememberBackgroundStep(container, hasShows = state?.hasShows == true)
    val context = LocalContext.current
    val syncStatus by remember(
        container,
    ) { container.sync.status }.collectAsStateWithLifecycle(initialValue = SyncStatus())
    HomeScreen(
        state,
        expandedShows = expandedShows,
        onToggleShow = onToggleShow,
        onOpenShow = onOpenShow,
        driveAttention = driveAttention(syncStatus),
        backgroundStep = step,
        onBackgroundStep = {
            val access = container.backgroundAccess
            when (step) {
                BackgroundStep.ALLOW_BACKGROUND -> {
                    access.open(context, access.askUnrestricted())
                }

                BackgroundStep.SAMSUNG_NEVER_SLEEPING -> {
                    container.scope.launch { container.settings.setSamsungStepDone() }
                    access.open(context, access.samsungNeverSleeping())
                }

                null -> {
                    // no card is showing
                }
            }
        },
        onDismissBackgroundStep = { container.scope.launch { container.settings.dismissBackgroundCard() } },
        refreshing = refreshing,
        onRefresh = { container.scope.launch { container.refresher.refreshAll(Refresher.Trigger.ON_DEMAND) } },
        onEpisode = { onOpenEpisode(EpisodeRef(it.podcastId, it.guid)) },
        onPlay = { container.playOrPause(EpisodeRef(it.podcastId, it.guid)) },
        nowPlaying = rememberNowPlaying(container),
        onEpisodeMore = { row ->
            onEpisodeMore(EpisodeTarget(EpisodeRef(row.podcastId, row.guid), row.title ?: row.guid, row.played == true))
        },
        onOpenSettings = onOpenSettings,
        onOpenHistory = onOpenHistory,
    )
}

/** How many stretches of listening the history page reads at first, and with each scroll to its end. */
private const val HISTORY_PAGE = 200

/** What bookmarks can be asked for, wherever they are listed; [edit] opens the shell's dialog. */
private class AppBookmarkActions(
    private val container: AppContainer,
    private val edit: (BookmarkDraft) -> Unit,
) : BookmarkActions {
    override fun play(
        ref: EpisodeRef,
        positionSec: Long,
    ) = container.player.play(ref, positionSec * 1000)

    override fun edit(bookmark: BookmarkDraft) = edit.invoke(bookmark)
}

@Composable
private fun TranscriptRoute(
    container: AppContainer,
    key: TranscriptKey,
    onBack: () -> Unit,
) {
    val ref = EpisodeRef(key.podcastId, key.guid)
    val viewModel = viewModel { TranscriptViewModel { container.transcripts.get(ref) } }
    val result by viewModel.result.collectAsStateWithLifecycle()
    val playerState = container.player.state.collectAsStateWithLifecycle()
    // The player reports its place several times a second; the page changes with the paragraph.
    val current by remember(result) {
        derivedStateOf {
            val state = playerState.value
            (result as? TranscriptResult.Found)?.paragraphs?.takeIf { state.episode == ref }?.indexAt(state.positionMs)
        }
    }
    TranscriptScreen(
        key.title,
        result,
        current,
        onBack = onBack,
        onPlayFrom = { container.player.play(ref, it) },
        onRetry = viewModel::load,
        found = key.paragraph,
    )
}

@Composable
private fun BookmarksRoute(
    container: AppContainer,
    actions: BookmarkActions,
    onBack: () -> Unit,
    onOpenEpisode: (EpisodeRef) -> Unit,
    notify: (message: Int, args: List<Any>) -> Unit,
) {
    val bookmarks by remember(container) { container.bookmarks.observeAll() }
        .collectAsStateWithLifecycle(initialValue = null)
    val export =
        rememberTextSaver(
            ExportFileType.MARKDOWN,
            text = {
                val episodes = BookmarkedEpisodes.of(bookmarks.orEmpty().map(BookmarkRow::summary))
                BookmarkedEpisodes.markdown(episodes, ZoneId.systemDefault())
            },
            onDone = { notify(if (it) R.string.bookmarks_exported else R.string.export_failed, emptyList()) },
        )
    BookmarksScreen(
        bookmarks,
        actions,
        onBack = onBack,
        onOpenEpisode = onOpenEpisode,
        onExport = { export("Sonic bookmarks ${LocalDate.now()}.md") },
    )
}

@OptIn(ExperimentalCoroutinesApi::class)
@Composable
private fun HistoryRoute(
    container: AppContainer,
    onBack: () -> Unit,
    onOpenEpisode: (EpisodeRef) -> Unit,
    onEpisodeMore: (EpisodeTarget) -> Unit,
    onOpenStats: () -> Unit,
) {
    var limit by rememberSaveable { mutableIntStateOf(HISTORY_PAGE) }
    // One flow for every limit, so the list stays as it is while a longer one is read.
    val history by remember(container) {
        snapshotFlow { limit }.flatMapLatest { container.listening.observeHistory(it) }
    }.collectAsStateWithLifecycle(initialValue = null)
    HistoryScreen(
        history,
        onBack = onBack,
        onOpen = { onOpenEpisode(EpisodeRef(it.podcastId, it.guid)) },
        onPlay = { container.playOrPause(EpisodeRef(it.podcastId, it.guid)) },
        onEpisodeMore = { row ->
            onEpisodeMore(EpisodeTarget(EpisodeRef(row.podcastId, row.guid), row.title ?: row.guid, row.played == true))
        },
        onMore = { limit += HISTORY_PAGE },
        onOpenStats = onOpenStats,
        nowPlaying = rememberNowPlaying(container),
    )
}

@Composable
private fun UpNextRoute(
    container: AppContainer,
    onBack: () -> Unit,
) {
    val rows by remember(container) { container.queue.observe() }.collectAsStateWithLifecycle(initialValue = null)
    UpNextScreen(
        rows = rows,
        onBack = onBack,
        onPlay = container.player::play,
        onRemove = { container.scope.launch { container.queue.remove(it) } },
        onReorder = { container.scope.launch { container.queue.replace(it) } },
        onClear = { container.scope.launch { container.queue.clear() } },
    )
}

/**
 * The episode actions, wherever the sheet opens. Queue and played-state writes run
 * in the app's scope, so closing the sheet (or the screen) does not cancel them.
 */
private class AppEpisodeActions(
    private val container: AppContainer,
    /** Shows a message: a string resource and its format arguments. */
    val notify: (message: Int, args: List<Any>) -> Unit,
    private val openPlaylistPicker: (EpisodeTarget) -> Unit,
    private val context: Context,
) : EpisodeActionHandler {
    override fun play(ref: EpisodeRef) = container.player.play(ref)

    override fun playNext(ref: EpisodeRef) {
        if (isCurrent(ref)) return
        container.scope.launch { container.queue.playNext(ref) }
        notify(R.string.queued_next, emptyList())
    }

    override fun playLast(ref: EpisodeRef) {
        if (isCurrent(ref)) return
        container.scope.launch { container.queue.playLast(ref) }
        notify(R.string.queued_last, emptyList())
    }

    override fun setPlayed(
        ref: EpisodeRef,
        played: Boolean,
    ) {
        container.scope.launch { container.listening.markPlayed(ref.podcastId, ref.guid, played) }
    }

    override fun addToPlaylist(target: EpisodeTarget) = openPlaylistPicker(target)

    override fun download(ref: EpisodeRef) {
        container.scope.launch {
            notify(
                if (container.downloads.download(ref)) R.string.download_added else R.string.download_unavailable,
                emptyList(),
            )
        }
    }

    override fun setSaved(
        ref: EpisodeRef,
        saved: Boolean,
    ) {
        container.scope.launch { container.saved.setSaved(ref, saved) }
        notify(if (saved) R.string.saved_episode else R.string.unsaved_episode, emptyList())
    }

    override fun removeDownload(ref: EpisodeRef) {
        container.scope.launch { container.downloads.remove(ref) }
    }

    override fun share(
        ref: EpisodeRef,
        positionSec: Long?,
    ) {
        container.scope.launch {
            val shared = container.listening.shared(ref, positionSec)
            if (shared == null) {
                notify(R.string.share_nothing, emptyList())
                return@launch
            }
            val send =
                Intent(Intent.ACTION_SEND)
                    .setType("text/plain")
                    .putExtra(Intent.EXTRA_TEXT, shared.message)
                    .putExtra(Intent.EXTRA_SUBJECT, shared.text)
            withContext(Dispatchers.Main) { context.startActivity(Intent.createChooser(send, null)) }
        }
    }

    /** Makes the bookmark, or gives one that is there its new note. */
    fun saveBookmark(
        draft: BookmarkDraft,
        note: String,
    ) {
        if (draft.id != null) {
            container.scope.launch { container.bookmarks.setNote(draft.id, note) }
            return
        }
        container.scope.launch { container.bookmarks.add(draft.ref, draft.positionSec, note) }
        notify(R.string.bookmark_added, listOf(BookmarkedEpisodes.moment(draft.positionSec)))
    }

    fun addTo(
        playlistId: String,
        name: String,
        ref: EpisodeRef,
    ) {
        container.scope.launch {
            val added = container.playlists.add(playlistId, ref)
            notify(if (added) R.string.added_to_playlist else R.string.already_in_playlist, listOf(name))
        }
    }

    fun addToNewPlaylist(
        name: String,
        ref: EpisodeRef,
    ) {
        container.scope.launch {
            val id = container.playlists.create(name)
            container.playlists.add(id, ref)
            notify(R.string.added_to_playlist, listOf(name.trim()))
        }
    }

    /** Queueing the episode that is playing would play it twice; it is already "now". */
    private fun isCurrent(ref: EpisodeRef) = container.player.state.value.episode == ref
}

/** The player screen's actions, sent to the playback service. */
private class ConnectionActions(
    private val container: AppContainer,
) : PlayerActions {
    private val player = container.player

    override fun togglePlayPause() = player.togglePlayPause()

    override fun seekBack() = player.seekBack()

    override fun seekForward() = player.seekForward()

    override fun seekTo(positionMs: Long) = player.seekTo(positionMs)

    override fun setSpeed(speed: Float) {
        player.setSpeed(speed)
        val show =
            player.state.value.episode
                ?.podcastId
        container.scope.launch { container.rememberSpeed(show, speed) }
    }

    override fun setSleep(setting: SleepSetting) = SleepTimer.set(setting)
}

@Composable
private fun LibraryRoute(
    container: AppContainer,
    onOpenShow: (String) -> Unit,
    onOpenPlaylist: (String) -> Unit,
    onOpenFolder: (String) -> Unit,
    onNewFolder: () -> Unit,
    onOpenBookmarks: () -> Unit,
    onOpenEpisode: (EpisodeRef) -> Unit,
    onEpisodeMore: (EpisodeTarget) -> Unit,
    onSearchDirectory: (String) -> Unit,
) {
    val saved by remember(container) { container.saved.observeAll() }.collectAsStateWithLifecycle(initialValue = null)
    val listing by rememberListing(container)
    val bookmarkCount by remember(container) { container.bookmarks.observeCount() }
        .collectAsStateWithLifecycle(initialValue = 0)
    val viewModel =
        viewModel {
            LibraryViewModel(container.library, container.playlists, container.scope)
        }
    val playlists by viewModel.playlists.collectAsStateWithLifecycle()
    val podcasts by viewModel.podcasts.collectAsStateWithLifecycle()
    val refreshing by container.refresher.refreshing.collectAsStateWithLifecycle()
    val addShow by viewModel.addShow.collectAsStateWithLifecycle()
    val snackbar = remember { SnackbarHostState() }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val importDone = stringResource(R.string.import_done)
    val importFailed = stringResource(R.string.import_failed)
    val playlistsDone = stringResource(R.string.import_playlists_done)
    val playlistsFailed = stringResource(R.string.import_playlists_failed)
    val playlistsNewer = stringResource(R.string.import_playlists_newer)

    val unreadable: () -> Unit = { scope.launch { snackbar.showSnackbar(importFailed) } }
    val pickOpml = rememberFilePicker(viewModel::importOpml, unreadable)
    val pickPlaylists = rememberFilePicker(viewModel::importPlaylists, unreadable)
    val exported = stringResource(R.string.export_opml_done)
    val notExported = stringResource(R.string.export_failed)
    val saveOpml =
        rememberTextSaver(
            ExportFileType.OPML,
            text = container.library::exportOpml,
            onDone = { scope.launch { snackbar.showSnackbar(if (it) exported else notExported) } },
        )
    LaunchedEffect(viewModel) {
        viewModel.events.collect { event ->
            val message =
                when (event) {
                    is LibraryEvent.Imported -> {
                        String.format(
                            importDone,
                            event.result.subscribed,
                            event.result.alreadyFollowed,
                            event.result.failed.size,
                        )
                    }

                    LibraryEvent.ImportFailed -> {
                        importFailed
                    }

                    is LibraryEvent.PlaylistsImported -> {
                        when (val result = event.result) {
                            is PlaylistImportResult.Imported -> {
                                String.format(playlistsDone, result.added, result.unchanged)
                            }

                            is PlaylistImportResult.Rejected -> {
                                LogCategory.APP.log.w("playlist import refused: %s", result.reason)
                                playlistsFailed
                            }

                            PlaylistImportResult.Newer -> {
                                playlistsNewer
                            }
                        }
                    }
                }
            snackbar.showSnackbar(message)
        }
    }
    LibraryScreen(
        podcasts = podcasts,
        refreshing = refreshing,
        addShow = addShow,
        onRefresh = { container.scope.launch { container.refresher.refreshAll(Refresher.Trigger.ON_DEMAND) } },
        onOpenShow = onOpenShow,
        onOpenAddShow = viewModel::openAddShow,
        onCloseAddShow = viewModel::closeAddShow,
        onSubscribe = viewModel::subscribe,
        // OPML files come as text/x-opml, application/xml or plain text, depending on the app that saved them.
        onImportOpml = { pickOpml(ImportFileTypes.OPML) },
        onExportOpml = { saveOpml("Sonic subscriptions ${LocalDate.now()}.opml") },
        playlists = playlists,
        onOpenPlaylist = onOpenPlaylist,
        onCreatePlaylist = viewModel::createPlaylist,
        onImportPlaylists = { pickPlaylists(ImportFileTypes.PLAYLISTS) },
        saved = saved,
        onOpenEpisode = { onOpenEpisode(EpisodeRef(it.podcastId, it.guid)) },
        onPlayEpisode = { container.playOrPause(EpisodeRef(it.podcastId, it.guid)) },
        onEpisodeMore = { row ->
            onEpisodeMore(EpisodeTarget(EpisodeRef(row.podcastId, row.guid), row.title ?: row.guid, row.played == true))
        },
        nowPlaying = rememberNowPlaying(container),
        onSearchDirectory = onSearchDirectory,
        onOpenFolder = onOpenFolder,
        onNewFolder = onNewFolder,
        bookmarkCount = bookmarkCount,
        onOpenBookmarks = onOpenBookmarks,
        listing = listing,
        onSort = { container.scope.launch { container.settings.setLibrarySort(it) } },
        snackbarHostState = snackbar,
    )
}

@Composable
private fun RecommendedRoute(
    container: AppContainer,
    podcastId: String,
    onBack: () -> Unit,
    onOpenShow: (String) -> Unit,
    onPreview: (ShowPreviewKey) -> Unit,
) {
    val shows by remember(container, podcastId) {
        container.library.observePodcast(podcastId).map { Credits.decode(it?.creditsJson).recommended }
    }.collectAsStateWithLifecycle(initialValue = emptyList())
    val viewModel = viewModel { RecommendedViewModel(container.library::previewHead) }
    val known by viewModel.known.collectAsStateWithLifecycle()
    val followed by container.search.followed.collectAsStateWithLifecycle(initialValue = FollowedShows(emptyList()))
    val following by container.search.following.collectAsStateWithLifecycle()
    RecommendedScreen(
        shows,
        known,
        followed,
        following,
        onName = viewModel::name,
        onOpen = { show ->
            val id = followed.podcastId(show.feedUrl)
            if (id != null) {
                onOpenShow(id)
            } else {
                onPreview(ShowPreviewKey(show.feedUrl, show.title, show.author, show.artworkUrl))
            }
        },
        onFollow = container.search::follow,
        onBack = onBack,
    )
}

@Composable
private fun FolderRoute(
    container: AppContainer,
    name: String,
    onBack: () -> Unit,
    onOpenShow: (String) -> Unit,
    onEdit: () -> Unit,
) {
    val shows by remember(container, name) {
        container.library.observePodcasts().map { all -> all.filter { it.folder == name } }
    }.collectAsStateWithLifecycle(initialValue = null)
    val listing by rememberListing(container)
    FolderScreen(
        name,
        // Sorted as Library is, which has the choice.
        remember(shows, listing) { shows?.let { listing?.shows(it) } },
        onBack = onBack,
        onOpenShow = onOpenShow,
        onEdit = onEdit,
        // The page closes by itself once the folder has no shows.
        onRemove = { container.scope.launch { container.library.removeFolder(name) } },
    )
}

@Composable
private fun FolderEditRoute(
    container: AppContainer,
    key: FolderEditKey,
    onClose: () -> Unit,
    onSaved: (String) -> Unit,
) {
    val podcasts by remember(container) { container.library.observePodcasts() }
        .collectAsStateWithLifecycle(initialValue = null)
    val scope = rememberCoroutineScope()
    FolderEditorScreen(
        original = key.original,
        podcasts = podcasts,
        adding = key.adding,
        onClose = onClose,
        onSave = { name, members ->
            // Saved in the app's scope; the screen waits for it, to open the folder by the name it got.
            val saved = container.scope.async { container.library.saveFolder(key.original, name, members) }
            scope.launch { saved.await()?.let(onSaved) }
        },
    )
}

@Composable
private fun ShowRoute(
    container: AppContainer,
    podcastId: String,
    onBack: () -> Unit,
    onOpenEpisode: (EpisodeRef) -> Unit,
    onEpisodeMore: (EpisodeTarget) -> Unit,
    onNewFolder: () -> Unit,
    onOpenRecommended: () -> Unit,
) {
    val viewModel = viewModel(key = podcastId) { ShowViewModel(podcastId, container.library) }
    val folders by remember(container) {
        container.library.observePodcasts().map { shows -> ShelvedShows.of(shows).folders.map { it.name } }
    }.collectAsStateWithLifecycle(initialValue = emptyList())
    val state by viewModel.state.collectAsStateWithLifecycle()
    val settings by remember(container) { container.settings.settings }.collectAsStateWithLifecycle(initialValue = null)
    ShowScreen(
        state = state,
        onBack = onBack,
        onUnfollow = { viewModel.unfollow(onDone = onBack) },
        generalSpeed = settings?.playbackSpeed ?: 1.0,
        onSettings = { container.scope.launch { container.library.setShowSettings(podcastId, it) } },
        folders = folders,
        onMoveToFolder = { container.scope.launch { container.library.moveToFolder(listOf(podcastId), it) } },
        onNewFolder = onNewFolder,
        onOpenRecommended = onOpenRecommended,
        onEpisode = { onOpenEpisode(EpisodeRef(it.podcastId, it.guid)) },
        onPlay = { container.playOrPause(EpisodeRef(it.podcastId, it.guid)) },
        nowPlaying = rememberNowPlaying(container),
        onEpisodeMore = { (episode, state, _) ->
            onEpisodeMore(
                EpisodeTarget(
                    EpisodeRef(episode.podcastId, episode.guid),
                    episode.title ?: episode.guid,
                    state is EpisodeState.Played,
                ),
            )
        },
    )
}

/**
 * Asks for permission to notify once, when the first show is followed: the
 * moment new-episode notifications start to mean something. After that the
 * switch in Settings asks (or opens the system page).
 */
@Composable
private fun AskForNotificationsOnce(container: AppContainer) {
    val context = LocalContext.current
    val hasShows by remember(container) { container.library.observePodcasts().map { it.isNotEmpty() } }
        .collectAsStateWithLifecycle(initialValue = false)
    val permission =
        rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
            LogCategory.APP.log.i("notification permission %s", if (granted) "granted" else "refused")
        }
    LaunchedEffect(hasShows) {
        if (!hasShows) return@LaunchedEffect
        val granted =
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
        if (granted || container.settings.notificationPermissionAsked.first()) return@LaunchedEffect
        container.settings.setNotificationPermissionAsked()
        permission.launch(Manifest.permission.POST_NOTIFICATIONS)
    }
}

/**
 * The setup step the plan asks for, as a card on Home once a show is followed
 * and background checks are on: first Android's battery exemption, then, on a
 * Samsung phone, its "Never sleeping apps" list. Null when there is nothing
 * to ask, or the listener said "Not now".
 */
@Composable
private fun rememberBackgroundStep(
    container: AppContainer,
    hasShows: Boolean,
): BackgroundStep? {
    val access = container.backgroundAccess
    val card by remember(
        container,
    ) { container.settings.backgroundCard }.collectAsStateWithLifecycle(initialValue = null)
    val settings by remember(container) { container.settings.settings }.collectAsStateWithLifecycle(initialValue = null)
    val samsung = remember(access) { access.hasSamsungSleepingApps() }
    // Read again on every return: the answer comes from a system dialog or screen.
    var unrestricted by remember { mutableStateOf(access.isUnrestricted()) }
    LifecycleResumeEffect(access) {
        unrestricted = access.isUnrestricted()
        onPauseOrDispose {}
    }
    val current = card
    return when {
        !hasShows || current == null || current.dismissed -> null
        settings?.refreshIntervalMinutes == 0 -> null
        !unrestricted -> BackgroundStep.ALLOW_BACKGROUND
        samsung && !current.samsungStepDone -> BackgroundStep.SAMSUNG_NEVER_SLEEPING
        else -> null
    }
}

/** The episode playing right now (not merely loaded and paused), for the rows' pause buttons. */
@Composable
private fun rememberNowPlaying(container: AppContainer): EpisodeRef? {
    val state by container.player.state.collectAsStateWithLifecycle()
    return state.episode.takeIf { state.isPlaying }
}

/** How Library is sorted; null until the settings and what the order goes by have been read. */
@Composable
private fun rememberListing(container: AppContainer): State<LibraryListing?> =
    remember(container) {
        val playing = container.player.state.map { state -> state.episode.takeIf { state.isPlaying } }
        libraryListings(
            container.settings.librarySort,
            container.listening.observeLastHeard(lastStarted(playing, container.clock::nowMillis)),
            container.library.observeLastUpdated(),
        )
    }.collectAsStateWithLifecycle(initialValue = null)

/** A row's round button: pauses the episode playing now, else plays this one (resuming where it was). */
private fun AppContainer.playOrPause(ref: EpisodeRef) {
    val state = player.state.value
    if (state.episode == ref && state.isPlaying) player.togglePlayPause() else player.play(ref)
}

/** The episode page, wired to the player, the library and the episode's actions sheet. */
@Composable
private fun EpisodeRoute(
    container: AppContainer,
    ref: EpisodeRef,
    bookmarkActions: BookmarkActions,
    onBack: () -> Unit,
    onOpenShow: (String) -> Unit,
    onMore: (EpisodeTarget) -> Unit,
    onOpenTranscript: (title: String) -> Unit,
) {
    val viewModel =
        viewModel(key = "${ref.podcastId}/${ref.guid}") {
            EpisodeViewModel(
                ref,
                container.library,
                container.listening,
                container.saved,
                container.downloadRepository,
                container.chapters,
                container.bookmarks,
                container.digests,
            )
        }
    val state by viewModel.state.collectAsStateWithLifecycle()
    val playing = rememberNowPlaying(container) == ref
    val current by rememberUpdatedState(state)
    val actions =
        remember(container, ref, bookmarkActions) {
            object : EpisodeActions, BookmarkActions by bookmarkActions {
                override fun play(startAtMs: Long?) = container.player.play(ref, startAtMs)

                override fun pause() = container.player.togglePlayPause()

                override fun setSaved(saved: Boolean) {
                    container.scope.launch { container.saved.setSaved(ref, saved) }
                }

                override fun download() {
                    container.scope.launch { container.downloads.download(ref) }
                }

                override fun removeDownload() {
                    container.scope.launch { container.downloads.remove(ref) }
                }

                override fun playNext() {
                    container.scope.launch { container.queue.playNext(ref) }
                }

                override fun openShow() = onOpenShow(ref.podcastId)

                override fun openTranscript() = onOpenTranscript(current?.title.orEmpty())

                override fun setSkipRules(rules: List<String>) {
                    container.scope.launch { container.library.setSkipChapters(ref.podcastId, rules) }
                }

                override fun more() {
                    val episode = current ?: return
                    onMore(EpisodeTarget(ref, episode.title, episode.state == EpisodeState.Played))
                }
            }
        }
    EpisodeScreen(state, playing, actions, onBack = onBack)
}

/**
 * The first run, wired to the library, the file picker, the notification
 * permission and the battery screens. What Android allows is read again on
 * every return to the screen, since the answers come from system dialogs.
 */
@Composable
private fun OnboardingRoute(container: AppContainer) {
    val viewModel = viewModel { OnboardingViewModel(container.library, container.playlists, container.scope) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    val context = LocalContext.current
    val access = container.backgroundAccess
    val samsung = remember(access) { access.hasSamsungSleepingApps() }
    val card by remember(
        container,
    ) { container.settings.backgroundCard }.collectAsStateWithLifecycle(initialValue = null)
    var notificationsAllowed by remember { mutableStateOf(container.notifier.canNotify()) }
    var unrestricted by remember { mutableStateOf(access.isUnrestricted()) }
    LifecycleResumeEffect(container) {
        notificationsAllowed = container.notifier.canNotify()
        unrestricted = access.isUnrestricted()
        onPauseOrDispose {}
    }
    val permission =
        rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
            notificationsAllowed = container.notifier.canNotify()
        }
    val pickSubscriptions =
        rememberFilePicker(viewModel::importSubscriptions) { viewModel.unreadable(subscriptions = true) }
    val pickPlaylists = rememberFilePicker(viewModel::importPlaylists) { viewModel.unreadable(subscriptions = false) }
    val syncStatus by remember(
        container,
    ) { container.sync.status }.collectAsStateWithLifecycle(initialValue = SyncStatus())
    val driveActions = rememberDriveSyncActions(container)
    val actions =
        object : OnboardingActions {
            override fun connectDrive() = driveActions.connect()

            override fun importSubscriptions() = pickSubscriptions(ImportFileTypes.OPML)

            override fun importSavedEpisodes() = pickPlaylists(ImportFileTypes.PLAYLISTS)

            override fun follow(address: String) = viewModel.follow(address)

            override fun next() = viewModel.next()

            override fun back() = viewModel.back()

            override fun allowNotifications() {
                // Asked here, so the shell does not ask again when the first show arrives.
                container.scope.launch { container.settings.setNotificationPermissionAsked() }
                permission.launch(Manifest.permission.POST_NOTIFICATIONS)
            }

            override fun allowBackground() = access.open(context, access.askUnrestricted())

            override fun openSamsungSleepingApps() {
                container.scope.launch { container.settings.setSamsungStepDone() }
                access.open(context, access.samsungNeverSleeping())
            }

            override fun finish() {
                container.scope.launch { container.settings.setOnboardingDone() }
            }
        }
    OnboardingScreen(
        state = state,
        setup =
            SetupStatus(
                notificationsAllowed = notificationsAllowed,
                backgroundUnrestricted = unrestricted,
                samsungSleepingApps = samsung,
                samsungStepDone = card?.samsungStepDone == true,
            ),
        actions = actions,
        drive = syncStatus,
    )
}
