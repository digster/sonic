package io.github.digster.sonic.ui.library

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import io.github.digster.sonic.core.data.ImportResult
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.PlaylistImportResult
import io.github.digster.sonic.core.data.PlaylistRepository
import io.github.digster.sonic.core.data.SubscribeResult
import io.github.digster.sonic.core.data.db.PlaylistSummary
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.opml.OpmlException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** One-off outcomes the screen shows as a snackbar. */
sealed interface LibraryEvent {
    data class Imported(
        val result: ImportResult,
    ) : LibraryEvent

    data object ImportFailed : LibraryEvent

    data class PlaylistsImported(
        val result: PlaylistImportResult,
    ) : LibraryEvent
}

/** The add-show dialog's state. */
data class AddShowState(
    val open: Boolean = false,
    val working: Boolean = false,
    val error: String? = null,
)

class LibraryViewModel(
    private val library: LibraryRepository,
    private val playlistRepository: PlaylistRepository,
    /**
     * Where changes the listener asked for run: the app's scope. Switching tabs
     * clears this view model, and an OPML import of many shows (each fetched
     * over the network) must not stop half-way when it does. A result that
     * arrives after the screen has gone is dropped with the channel.
     */
    private val work: CoroutineScope,
) : ViewModel() {
    /** Null until the database has answered, so the screen does not flash "empty". */
    val podcasts: StateFlow<List<PodcastEntity>?> =
        library.observePodcasts().stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    val playlists: StateFlow<List<PlaylistSummary>?> =
        playlistRepository.observeAll().stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    fun createPlaylist(name: String) {
        work.launch { playlistRepository.create(name) }
    }

    /** Imports a playlists file, such as the one the Spotify import writes next to its OPML. */
    fun importPlaylists(data: ByteArray) {
        work.launch { _events.send(LibraryEvent.PlaylistsImported(playlistRepository.import(data))) }
    }

    private val _addShow = MutableStateFlow(AddShowState())
    val addShow: StateFlow<AddShowState> = _addShow.asStateFlow()

    private val _events = Channel<LibraryEvent>(Channel.BUFFERED)
    val events: Flow<LibraryEvent> = _events.receiveAsFlow()

    fun openAddShow() = _addShow.update { AddShowState(open = true) }

    /** Follows every show in an OPML subscription list, such as the Spotify import's. */
    fun importOpml(data: ByteArray) {
        work.launch {
            val event =
                try {
                    LibraryEvent.Imported(library.importOpml(data))
                } catch (_: OpmlException) {
                    LibraryEvent.ImportFailed
                }
            _events.send(event)
        }
    }

    fun closeAddShow() = _addShow.update { AddShowState() }

    /** Follows the address; the dialog closes on success and shows the reason otherwise. */
    fun subscribe(address: String) {
        _addShow.update { it.copy(working = true, error = null) }
        work.launch {
            when (val result = library.subscribe(address)) {
                is SubscribeResult.Subscribed -> {
                    _addShow.update { AddShowState() }
                }

                is SubscribeResult.AlreadyFollowed -> {
                    _addShow.update {
                        it.copy(working = false, error = "You already follow this show.")
                    }
                }

                is SubscribeResult.Failed -> {
                    _addShow.update { it.copy(working = false, error = result.reason) }
                }
            }
        }
    }
}
