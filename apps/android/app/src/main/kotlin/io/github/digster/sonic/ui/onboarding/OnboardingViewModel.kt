package io.github.digster.sonic.ui.onboarding

import androidx.lifecycle.ViewModel
import io.github.digster.sonic.core.data.ImportResult
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.PlaylistImportResult
import io.github.digster.sonic.core.data.PlaylistRepository
import io.github.digster.sonic.core.data.SubscribeResult
import io.github.digster.sonic.core.data.opml.OpmlException
import io.github.digster.sonic.logging.LogCategory
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

/** The two first-run steps. */
enum class OnboardingStep { SHOWS, STAY_UP_TO_DATE }

/** How an import went, for a line under its button. */
sealed interface ImportOutcome {
    data object Working : ImportOutcome

    data class Subscriptions(
        val result: ImportResult,
    ) : ImportOutcome

    data class Playlists(
        val result: PlaylistImportResult,
    ) : ImportOutcome

    /** The file could not be read, or is not the kind asked for. */
    data object Unreadable : ImportOutcome
}

/** Following a show by its address, typed on the first step. */
sealed interface FollowOutcome {
    data object Working : FollowOutcome

    data class Followed(
        val title: String?,
    ) : FollowOutcome

    data class Failed(
        val reason: String,
    ) : FollowOutcome
}

data class OnboardingState(
    val step: OnboardingStep = OnboardingStep.SHOWS,
    val subscriptions: ImportOutcome? = null,
    val playlists: ImportOutcome? = null,
    val follow: FollowOutcome? = null,
)

/**
 * The first run (plan, phase 1: "Onboarding: import the subscription list and
 * the playlist of episodes saved in Spotify"): bring shows in, then set Sonic
 * up to find new episodes on time. Each import reports on its own line, so the
 * listener sees what each file did before moving on.
 */
class OnboardingViewModel(
    private val library: LibraryRepository,
    private val playlists: PlaylistRepository,
    /**
     * Where imports run: the app's scope, so finishing the first run while an
     * import is still going does not cancel it (the shows keep arriving on Home).
     */
    private val work: CoroutineScope,
) : ViewModel() {
    private val log get() = LogCategory.APP.log
    private val _state = MutableStateFlow(OnboardingState())
    val state: StateFlow<OnboardingState> = _state.asStateFlow()

    /** Follows every show in an OPML file: the Spotify import's, or any podcast app's export. */
    fun importSubscriptions(data: ByteArray) {
        _state.update { it.copy(subscriptions = ImportOutcome.Working) }
        work.launch {
            val outcome =
                try {
                    ImportOutcome.Subscriptions(library.importOpml(data))
                } catch (error: OpmlException) {
                    log.w("onboarding: not an OPML file: %s", error.message)
                    ImportOutcome.Unreadable
                }
            _state.update { it.copy(subscriptions = outcome) }
        }
    }

    /** Imports a playlists file, such as the Spotify import's saved episodes. */
    fun importPlaylists(data: ByteArray) {
        _state.update { it.copy(playlists = ImportOutcome.Working) }
        work.launch {
            val result = playlists.import(data)
            _state.update { it.copy(playlists = ImportOutcome.Playlists(result)) }
        }
    }

    /** A file the picker could not read. */
    fun unreadable(subscriptions: Boolean) =
        _state.update {
            if (subscriptions) {
                it.copy(
                    subscriptions = ImportOutcome.Unreadable,
                )
            } else {
                it.copy(playlists = ImportOutcome.Unreadable)
            }
        }

    fun follow(address: String) {
        if (address.isBlank()) return
        _state.update { it.copy(follow = FollowOutcome.Working) }
        work.launch {
            val outcome =
                when (val result = library.subscribe(address)) {
                    is SubscribeResult.Subscribed -> FollowOutcome.Followed(result.title)
                    is SubscribeResult.AlreadyFollowed -> FollowOutcome.Failed("You already follow this show.")
                    is SubscribeResult.Failed -> FollowOutcome.Failed(result.reason)
                }
            _state.update { it.copy(follow = outcome) }
        }
    }

    fun next() = _state.update { it.copy(step = OnboardingStep.STAY_UP_TO_DATE) }

    fun back() = _state.update { it.copy(step = OnboardingStep.SHOWS) }
}
