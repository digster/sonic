package io.github.digster.sonic.ui

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.List
import androidx.compose.material.icons.filled.Home
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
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
import io.github.digster.sonic.R
import io.github.digster.sonic.SonicApplication
import io.github.digster.sonic.logging.LogCategory
import io.github.digster.sonic.ui.home.HomeScreen
import io.github.digster.sonic.ui.home.HomeViewModel
import io.github.digster.sonic.ui.library.LibraryEvent
import io.github.digster.sonic.ui.library.LibraryScreen
import io.github.digster.sonic.ui.library.LibraryViewModel
import io.github.digster.sonic.ui.show.ShowScreen
import io.github.digster.sonic.ui.show.ShowViewModel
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
    )

/** The app shell: tabs along the bottom (one thumb on the phone), screens above. */
@Composable
fun SonicApp(container: AppContainer = (LocalContext.current.applicationContext as SonicApplication).container) {
    val backStack = rememberNavBackStack(HomeKey)
    val root = backStack.firstOrNull()
    Scaffold(
        bottomBar = {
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
                    entry<HomeKey> { HomeRoute(container) }
                    entry<LibraryKey> { LibraryRoute(container, onOpenShow = { backStack.add(ShowKey(it)) }) }
                    entry<ShowKey> { key ->
                        ShowRoute(container, key.podcastId, onBack = { backStack.removeLastOrNull() })
                    }
                },
        )
    }
}

@Composable
private fun HomeRoute(container: AppContainer) {
    val viewModel = viewModel { HomeViewModel(container.library) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    val snackbar = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val playerComing = stringResource(R.string.player_coming)
    HomeScreen(
        state,
        onEpisode = { scope.launch { snackbar.showSnackbar(playerComing) } },
        snackbarHostState = snackbar,
    )
}

@Composable
private fun LibraryRoute(
    container: AppContainer,
    onOpenShow: (String) -> Unit,
) {
    val viewModel = viewModel { LibraryViewModel(container.library) }
    val podcasts by viewModel.podcasts.collectAsStateWithLifecycle()
    val refreshing by viewModel.refreshing.collectAsStateWithLifecycle()
    val addShow by viewModel.addShow.collectAsStateWithLifecycle()
    val snackbar = remember { SnackbarHostState() }
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val importDone = stringResource(R.string.import_done)
    val importFailed = stringResource(R.string.import_failed)
    val picker =
        rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri: Uri? ->
            if (uri == null) return@rememberLauncherForActivityResult
            scope.launch {
                val bytes =
                    withContext(Dispatchers.IO) {
                        runCatching { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } }.getOrNull()
                    }
                if (bytes == null) {
                    LogCategory.APP.log.w("could not read the chosen file")
                    snackbar.showSnackbar(importFailed)
                } else {
                    viewModel.importOpml(bytes)
                }
            }
        }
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
        snackbarHostState = snackbar,
    )
}

@Composable
private fun ShowRoute(
    container: AppContainer,
    podcastId: String,
    onBack: () -> Unit,
) {
    val viewModel = viewModel(key = podcastId) { ShowViewModel(podcastId, container.library) }
    val state by viewModel.state.collectAsStateWithLifecycle()
    val snackbar = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val playerComing = stringResource(R.string.player_coming)
    ShowScreen(
        state = state,
        onBack = onBack,
        onUnfollow = { viewModel.unfollow(onDone = onBack) },
        onEpisode = { scope.launch { snackbar.showSnackbar(playerComing) } },
        snackbarHostState = snackbar,
    )
}
