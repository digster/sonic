package io.github.digster.sonic.core.playback

import android.content.ComponentName
import android.content.Context
import androidx.core.content.ContextCompat
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import timber.log.Timber
import java.util.concurrent.CancellationException
import java.util.concurrent.ExecutionException

/** What the screens show of the player. */
data class PlayerState(
    /** Null when nothing is loaded. */
    val episode: EpisodeRef? = null,
    val title: String? = null,
    val podcastTitle: String? = null,
    val artworkUrl: String? = null,
    val isPlaying: Boolean = false,
    val isBuffering: Boolean = false,
    val positionMs: Long = 0,
    val durationMs: Long? = null,
    val speed: Float = 1f,
    /** Why the episode stopped, or never started; null while nothing is wrong. */
    val problem: PlaybackProblem? = null,
)

/**
 * The app's handle on [PlaybackService]: a MediaController, connected while the
 * UI is visible ([connect] and [release] follow the activity), and a [state]
 * the screens observe. Commands sent before the connection is ready run once it is.
 */
class PlayerConnection(
    private val context: Context,
    /** Builds the controller; tests give one that never connects, or fails. */
    private val connector: (Context) -> ListenableFuture<MediaController> = { buildController(it) },
) {
    private val scope = MainScope()
    private val current = MutableStateFlow(PlayerState())
    val state: StateFlow<PlayerState> = current.asStateFlow()

    private var future: ListenableFuture<MediaController>? = null
    private var controller: MediaController? = null
    private val pending = mutableListOf<(MediaController) -> Unit>()
    private var ticker: Job? = null
    private val log get() = Timber.tag("sonic.player")
    private val lasting = LastingProblem(scope, ::publish)

    private val listener =
        object : Player.Listener {
            override fun onEvents(
                player: Player,
                events: Player.Events,
            ) = publish()
        }

    fun connect() {
        if (future != null) return
        val building = connector(context)
        future = building
        building.addListener({
            // Released, or connecting anew, before this one finished: release() let it go already.
            // Locking the phone right after opening Sonic does this; it is not a failure.
            if (future !== building) return@addListener
            val connected =
                try {
                    building.get()
                } catch (cancelled: CancellationException) {
                    log.d("player connection cancelled")
                    future = null
                    return@addListener
                } catch (failed: ExecutionException) {
                    log.e(failed.cause ?: failed, "could not connect to the player")
                    future = null // the next command tries again
                    return@addListener
                }
            controller = connected
            connected.addListener(listener)
            pending.forEach { it(connected) }
            pending.clear()
            publish()
        }, ContextCompat.getMainExecutor(context))
    }

    fun release() {
        ticker?.cancel()
        controller?.removeListener(listener)
        future?.let(MediaController::releaseFuture)
        future = null
        controller = null
    }

    /**
     * Plays an episode: from where it was left (the service looks up the
     * position), or from [startAtMs], such as a timestamp in its show notes.
     * The episode already loaded is not loaded again: it seeks, or just plays.
     */
    fun play(
        ref: EpisodeRef,
        startAtMs: Long? = null,
    ) = command {
        if (it.currentMediaItem?.mediaId == MediaIds.encode(ref)) {
            startAtMs?.let(it::seekTo)
        } else {
            val item = MediaItem.Builder().setMediaId(MediaIds.encode(ref)).build()
            if (startAtMs != null) it.setMediaItem(item, startAtMs) else it.setMediaItem(item)
            it.prepare()
        }
        it.playAgain()
    }

    fun togglePlayPause() = command { if (it.isPlaying) it.pause() else it.playAgain() }

    fun seekBack() = command { it.seekBack() }

    fun seekForward() = command { it.seekForward() }

    fun seekTo(positionMs: Long) = command { it.seekTo(positionMs) }

    /** Speeds run from 0.5x to 3x in steps of 0.1 (plan, "Player"). */
    fun setSpeed(speed: Float) = command { it.setPlaybackSpeed(speed.coerceIn(0.5f, 3f)) }

    private fun command(action: (MediaController) -> Unit) {
        val ready = controller
        if (ready != null) action(ready) else pending += action
        connect()
    }

    private fun publish() {
        val player = controller ?: return
        val item = player.currentMediaItem
        val metadata = player.mediaMetadata
        lasting.follow(player)
        current.value =
            PlayerState(
                episode = item?.mediaId?.let(MediaIds::decode),
                title = metadata.title?.toString(),
                podcastTitle = metadata.artist?.toString(),
                artworkUrl = metadata.artworkUri?.toString(),
                isPlaying = player.isPlaying,
                isBuffering = player.playbackState == Player.STATE_BUFFERING,
                positionMs = player.currentPosition.coerceAtLeast(0),
                durationMs = player.duration.takeIf { it != C.TIME_UNSET && it > 0 },
                speed = player.playbackParameters.speed,
                problem = lasting.problem,
            )
        // While playing, the position moves without events: refresh it for the scrubber.
        if (player.isPlaying && ticker?.isActive != true) {
            ticker =
                scope.launch {
                    while (isActive && controller?.isPlaying == true) {
                        delay(500)
                        publish()
                    }
                }
        }
    }
}

/** The real connection: a MediaController bound to [PlaybackService]. */
private fun buildController(context: Context): ListenableFuture<MediaController> =
    MediaController
        .Builder(context, SessionToken(context, ComponentName(context, PlaybackService::class.java)))
        .buildAsync()
