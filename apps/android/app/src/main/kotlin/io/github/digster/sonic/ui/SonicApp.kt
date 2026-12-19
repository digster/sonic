package io.github.digster.sonic.ui

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.Home
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalResources
import androidx.compose.ui.res.stringResource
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
import io.github.digster.sonic.core.data.PlaylistImportResult
import io.github.digster.sonic.core.data.download.AutoDownload
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.playback.PlayerConnection
import io.github.digster.sonic.core.playback.SleepSetting
import io.github.digster.sonic.core.playback.SleepTimer
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.components.SonicIcons
import io.github.digster.sonic.ui.downloads.DownloadsScreen
import io.github.digster.sonic.ui.episode.EpisodeActionHandler
import io.github.digster.sonic.ui.episode.EpisodeActionsSheet
import io.github.digster.sonic.ui.episode.EpisodeTarget
import io.github.digster.sonic.ui.home.HomeScreen
import io.github.digster.sonic.ui.home.HomeViewModel
import io.github.digster.sonic.ui.library.LibraryEvent
import io.github.digster.sonic.ui.library.LibraryScreen
import io.github.digster.sonic.ui.library.LibraryViewModel
import io.github.digster.sonic.ui.player.MiniPlayer
import io.github.digster.sonic.ui.player.PlayerActions
import io.github.digster.sonic.ui.player.PlayerScreen
import io.github.digster.sonic.ui.playlist.AddToPlaylistDialog
import io.github.digster.sonic.ui.playlist.PlaylistActions
import io.github.digster.sonic.ui.playlist.PlaylistNameDialog
import io.github.digster.sonic.ui.playlist.PlaylistScreen
import io.github.digster.sonic.ui.settings.SettingsActions
import io.github.digster.sonic.ui.settings.SettingsScreen
import io.github.digster.sonic.ui.show.ShowScreen
import io.github.digster.sonic.ui.show.ShowViewModel
import io.github.digster.sonic.ui.upnext.UpNextScreen
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable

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
data object SettingsKey : NavKey

@Serializable
data class PlaylistKey(
    val playlistId: String,
) : NavKey

@Serializable
data class ShowKey(
    val podcastId: String,
) : NavKey

private data class Tab(
    val key: NavKey,
    val label: Int,
    val icon: ImageVector,
)

private val tabs =
    listOf(
        Tab(HomeKey, R.string.nav_home, Icons.Filled.Home),
        Tab(LibraryKey, R.string.nav_library, Icons.AutoMirrored.Filled.List),
        Tab(DownloadsKey, R.string.nav_downloads, SonicIcons.Download),
    )

/** The app shell: tabs along the bottom (one thumb on the phone), screens above. */
@Composable
fun SonicApp(container: AppContainer = (LocalContext.current.applicationContext as SonicApplication).container) {
    val backStack = rememberNavBackStack(HomeKey)
    val root = backStack.firstOrNull()
    val playerState by container.player.state.collectAsStateWithLifecycle()
    val sleep by SleepTimer.setting.collectAsStateWithLifecycle()
    val actions = remember(container) { ConnectionActions(container.player) }
    // App-wide messages ("Will play next") sit above the mini player and tabs.
    val snackbar = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val resources = LocalResources.current
    // The episode whose actions sheet is open, if any; then the one being added to a playlist.
    var sheetFor by remember { mutableStateOf<EpisodeTarget?>(null) }
    var pickPlaylistFor by remember { mutableStateOf<EpisodeTarget?>(null) }
    var newPlaylistFor by remember { mutableStateOf<EpisodeTarget?>(null) }
    val episodeActions =
        remember(container, resources) {
            AppEpisodeActions(
                container,
                notify = { message, args ->
                    scope.launch {
                        snackbar.currentSnackbarData?.dismiss()
                        snackbar.showSnackbar(resources.getString(message, *args.toTypedArray()))
                    }
                },
                openPlaylistPicker = { pickPlaylistFor = it },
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
            modifier = Modifier.padding(padding),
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
                            onEpisodeMore = { sheetFor = it },
                            onOpenSettings = { backStack.add(SettingsKey) },
                        )
                    }
                    entry<DownloadsKey> { DownloadsRoute(container, onEpisodeMore = { sheetFor = it }) }
                    entry<SettingsKey> { SettingsRoute(container, onBack = { backStack.removeLastOrNull() }) }
                    entry<PlayerKey> {
                        PlayerScreen(
                            playerState,
                            sleep,
                            actions,
                            onClose = { backStack.removeLastOrNull() },
                            onOpenUpNext = { backStack.add(UpNextKey) },
                        )
                    }
                    entry<UpNextKey> { UpNextRoute(container, onBack = { backStack.removeLastOrNull() }) }
                    entry<LibraryKey> {
                        LibraryRoute(
                            container,
                            onOpenShow = { backStack.add(ShowKey(it)) },
                            onOpenPlaylist = { backStack.add(PlaylistKey(it)) },
                        )
                    }
                    entry<PlaylistKey> { key ->
                        PlaylistRoute(container, key.playlistId, onBack = { backStack.removeLastOrNull() })
                    }
                    entry<ShowKey> { key ->
                        ShowRoute(
                            container,
                            key.podcastId,
                            onBack = { backStack.removeLastOrNull() },
                            onEpisodeMore = { sheetFor = it },
                        )
                    }
                },
        )
    }
    sheetFor?.let { target ->
        val download by remember(target.ref) { container.downloadRepository.observe(target.ref) }
            .collectAsStateWithLifecycle(initialValue = null)
        EpisodeActionsSheet(target, episodeActions, onDismiss = { sheetFor = null }, download = download)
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

@Composable
private fun PlaylistRoute(
    container: AppContainer,
    playlistId: String,
    onBack: () -> Unit,
) {
    val playlist by remember(playlistId) { container.playlists.observe(playlistId) }
        .collectAsStateWithLifecycle(initialValue = null)
    val items by remember(playlistId) { container.playlists.observeItems(playlistId) }
        .collectAsStateWithLifecycle(initialValue = null)
    val currentOnBack by rememberUpdatedState(onBack)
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
    PlaylistScreen(playlist, items, actions, onBack = onBack)
}

@Composable
private fun DownloadsRoute(
    container: AppContainer,
    onEpisodeMore: (EpisodeTarget) -> Unit,
) {
    val rows by remember(container) { container.downloadRepository.observeRows() }
        .collectAsStateWithLifecycle(initialValue = null)
    val bytes by remember(container) { container.downloadRepository.observeBytesOnDisk() }
        .collectAsStateWithLifecycle(initialValue = 0L)
    val settings by remember(container) { container.settings.settings }.collectAsStateWithLifecycle(initialValue = null)
    DownloadsScreen(
        rows = rows,
        bytesOnDisk = bytes,
        wifiOnly = settings?.wifiOnly ?: true,
        onPlay = { container.player.play(EpisodeRef(it.podcastId, it.guid)) },
        onMore = { row ->
            onEpisodeMore(EpisodeTarget(EpisodeRef(row.podcastId, row.guid), row.title ?: row.guid, row.played == true))
        },
    )
}

@Composable
private fun SettingsRoute(
    container: AppContainer,
    onBack: () -> Unit,
) {
    val settings by remember(container) { container.settings.settings }.collectAsStateWithLifecycle(initialValue = null)
    val actions =
        remember(container) {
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
            }
        }
    SettingsScreen(settings, BuildConfig.VERSION_NAME, actions, onBack = onBack)
}

@Composable
private fun HomeRoute(
    container: AppContainer,
    onEpisodeMore: (EpisodeTarget) -> Unit,
    onOpenSettings: () -> Unit,
) {
    val viewModel = viewModel { HomeViewModel(container.library) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    HomeScreen(
        state,
        onEpisode = { container.player.play(EpisodeRef(it.podcastId, it.guid)) },
        onEpisodeMore = { row ->
            onEpisodeMore(EpisodeTarget(EpisodeRef(row.podcastId, row.guid), row.title ?: row.guid, row.played == true))
        },
        onOpenSettings = onOpenSettings,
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
    private val notify: (message: Int, args: List<Any>) -> Unit,
    private val openPlaylistPicker: (EpisodeTarget) -> Unit,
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

    override fun removeDownload(ref: EpisodeRef) {
        container.scope.launch { container.downloads.remove(ref) }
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
    private val player: PlayerConnection,
) : PlayerActions {
    override fun togglePlayPause() = player.togglePlayPause()

    override fun seekBack() = player.seekBack()

    override fun seekForward() = player.seekForward()

    override fun seekTo(positionMs: Long) = player.seekTo(positionMs)

    override fun setSpeed(speed: Float) = player.setSpeed(speed)

    override fun setSleep(setting: SleepSetting) = SleepTimer.set(setting)
}

@Composable
private fun LibraryRoute(
    container: AppContainer,
    onOpenShow: (String) -> Unit,
    onOpenPlaylist: (String) -> Unit,
) {
    val viewModel =
        viewModel {
            LibraryViewModel(
                container.library,
                container.playlists,
                onRefreshed = container.downloads::afterRefresh,
            )
        }
    val playlists by viewModel.playlists.collectAsStateWithLifecycle()
    val podcasts by viewModel.podcasts.collectAsStateWithLifecycle()
    val refreshing by viewModel.refreshing.collectAsStateWithLifecycle()
    val addShow by viewModel.addShow.collectAsStateWithLifecycle()
    val snackbar = remember { SnackbarHostState() }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val importDone = stringResource(R.string.import_done)
    val importFailed = stringResource(R.string.import_failed)
    val playlistsDone = stringResource(R.string.import_playlists_done)
    val playlistsFailed = stringResource(R.string.import_playlists_failed)
    val playlistsNewer = stringResource(R.string.import_playlists_newer)

    // Both imports read a file the listener picks; only what is done with the bytes differs.
    fun reader(onBytes: (ByteArray) -> Unit): (Uri?) -> Unit =
        { uri ->
            if (uri != null) {
                scope.launch {
                    val bytes =
                        withContext(Dispatchers.IO) {
                            runCatching { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } }
                                .getOrNull()
                        }
                    if (bytes == null) {
                        LogCategory.APP.log.w("could not read the chosen file")
                        snackbar.showSnackbar(importFailed)
                    } else {
                        onBytes(bytes)
                    }
                }
            }
        }
    val picker =
        rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument(), reader(viewModel::importOpml))
    val playlistPicker =
        rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument(), reader(viewModel::importPlaylists))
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
        onRefresh = viewModel::refresh,
        onOpenShow = onOpenShow,
        onOpenAddShow = viewModel::openAddShow,
        onCloseAddShow = viewModel::closeAddShow,
        onSubscribe = viewModel::subscribe,
        // OPML files come as text/x-opml, application/xml or plain text, depending on the app that saved them.
        onImportOpml = {
            picker.launch(
                arrayOf("text/x-opml", "text/xml", "application/xml", "text/plain", "application/octet-stream"),
            )
        },
        playlists = playlists,
        onOpenPlaylist = onOpenPlaylist,
        onCreatePlaylist = viewModel::createPlaylist,
        // Playlist files are JSON; some apps save them as plain text or untyped.
        onImportPlaylists = {
            playlistPicker.launch(
                arrayOf("application/json", "text/plain", "application/octet-stream"),
            )
        },
        snackbarHostState = snackbar,
    )
}

@Composable
private fun ShowRoute(
    container: AppContainer,
    podcastId: String,
    onBack: () -> Unit,
    onEpisodeMore: (EpisodeTarget) -> Unit,
) {
    val viewModel = viewModel(key = podcastId) { ShowViewModel(podcastId, container.library) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    ShowScreen(
        state = state,
        onBack = onBack,
        onUnfollow = { viewModel.unfollow(onDone = onBack) },
        onEpisode = { container.player.play(EpisodeRef(it.podcastId, it.guid)) },
        onEpisodeMore = { (episode, state) ->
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
