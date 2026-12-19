package io.github.digster.sonic.core.playback

import android.app.PendingIntent
import android.content.Intent
import android.os.Bundle
import androidx.annotation.OptIn
import androidx.core.net.toUri
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.CommandButton
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.QueueRepository
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import timber.log.Timber

/**
 * Plays episodes in the background (plan: "Playback service").
 *
 * Media3 gives the rest through the session: the media notification and
 * lock-screen controls, headset and Bluetooth buttons, audio focus, and a
 * pause when headphones are unplugged. The service adds what is Sonic's:
 * episodes resolved from the library (the app sends only an id), resume
 * positions, the show's speed, the listening recorder, and the sleep timer.
 */
class PlaybackService : MediaSessionService() {
    private val scope = MainScope()
    private lateinit var player: ExoPlayer
    private lateinit var recorder: PlaybackRecorder
    private lateinit var listening: ListeningRepository
    private lateinit var queue: QueueRepository
    private var session: MediaSession? = null
    private var sleepJob: Job? = null

    private val log get() = Timber.tag("sonic.player")

    // Media3 marks media button preferences "unstable" (they may still change); they are
    // its documented way to put 15/30-second skips in the notification and on the lock screen.
    @OptIn(UnstableApi::class)
    override fun onCreate() {
        super.onCreate()
        val environment = (application as PlaybackEnvironment.Provider).playbackEnvironment
        listening = environment.listening
        queue = environment.queue
        recorder = PlaybackRecorder(RepositorySink(listening), System::currentTimeMillis)
        player =
            ExoPlayer
                .Builder(this)
                .setAudioAttributes(
                    AudioAttributes
                        .Builder()
                        .setUsage(C.USAGE_MEDIA)
                        .setContentType(C.AUDIO_CONTENT_TYPE_SPEECH)
                        .build(),
                    // handleAudioFocus =
                    true,
                ).setHandleAudioBecomingNoisy(true) // pause when headphones come out
                .setSeekBackIncrementMs(SEEK_BACK_MS)
                .setSeekForwardIncrementMs(SEEK_FORWARD_MS)
                .setWakeMode(C.WAKE_MODE_NETWORK)
                .build()
        player.addListener(PlayerEvents())
        session =
            MediaSession
                .Builder(this, player)
                .setCallback(SessionCallback())
                .setMediaButtonPreferences(skipButtons())
                .apply { sessionActivity()?.let(::setSessionActivity) }
                .build()
        scope.launch { tickWhilePlaying() }
        scope.launch { SleepTimer.setting.collect(::applySleep) }
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Swiping the app away while paused ends the service; while playing it keeps going.
        if (!player.playWhenReady || player.mediaItemCount == 0) stopSelf()
    }

    override fun onDestroy() {
        // Save where things stand before going; bounded so shutdown cannot hang.
        val position = player.currentPosition
        val duration = player.durationOrNull()
        runBlocking(Dispatchers.IO) { withTimeoutOrNull(2_000) { recorder.leaving(position, duration) } }
        scope.cancel()
        session?.release()
        session = null
        player.release()
        super.onDestroy()
    }

    /** Skip back 15 and forward 30 in the notification, the lock screen and the car. */
    @OptIn(UnstableApi::class)
    private fun skipButtons(): ImmutableList<CommandButton> =
        ImmutableList.of(
            CommandButton
                .Builder(CommandButton.ICON_SKIP_BACK_15)
                .setPlayerCommand(Player.COMMAND_SEEK_BACK)
                .setDisplayName("Back 15 seconds")
                .setSlots(CommandButton.SLOT_BACK)
                .build(),
            CommandButton
                .Builder(CommandButton.ICON_SKIP_FORWARD_30)
                .setPlayerCommand(Player.COMMAND_SEEK_FORWARD)
                .setDisplayName("Forward 30 seconds")
                .setSlots(CommandButton.SLOT_FORWARD)
                .build(),
        )

    /** Tapping the notification opens the app. */
    private fun sessionActivity(): PendingIntent? {
        val launch = packageManager.getLaunchIntentForPackage(packageName) ?: return null
        return PendingIntent.getActivity(
            this,
            0,
            launch,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    private suspend fun tickWhilePlaying() {
        while (scope.isActive) {
            delay(TICK_MS)
            if (player.isPlaying) recorder.tick(player.currentPosition, player.durationOrNull())
        }
    }

    // pauseAtEndOfMediaItems (for "end of episode") is also one of Media3's "unstable" APIs.
    @OptIn(UnstableApi::class)
    private fun applySleep(setting: SleepSetting) {
        sleepJob?.cancel()
        player.volume = 1f
        player.pauseAtEndOfMediaItems = setting == SleepSetting.EndOfEpisode
        if (setting !is SleepSetting.At) return
        sleepJob =
            scope.launch {
                while (isActive) {
                    val remaining = setting.untilMillis - System.currentTimeMillis()
                    if (remaining <= 0) {
                        player.pause()
                        log.i("sleep timer: paused")
                        SleepTimer.set(SleepSetting.Off) // restores the volume through applySleep
                        break
                    }
                    player.volume = SleepTimer.volume(remaining)
                    delay(250)
                }
            }
    }

    private fun Player.durationOrNull(): Long? = duration.takeIf { it != C.TIME_UNSET && it > 0 }

    /** The playable item and its resume position in seconds, or null if it cannot play. */
    private suspend fun resolve(mediaId: String): Pair<MediaItem, Long>? {
        val ref = MediaIds.decode(mediaId) ?: return null
        val episode = listening.playable(ref.podcastId, ref.guid) ?: return null
        val extras = Bundle().apply { episode.playbackSpeed?.let { putDouble(EXTRA_SPEED, it) } }
        val metadata =
            MediaMetadata
                .Builder()
                .setTitle(episode.title)
                .setArtist(episode.podcastTitle)
                .setAlbumTitle(episode.podcastTitle)
                .setArtworkUri(episode.artworkUrl?.toUri())
                .setDurationMs(episode.durationSec?.times(1000))
                .setMediaType(MediaMetadata.MEDIA_TYPE_PODCAST_EPISODE)
                .setExtras(extras)
                .build()
        val item =
            MediaItem
                .Builder()
                .setMediaId(mediaId)
                .setUri(episode.audioUrl)
                .setMediaMetadata(metadata)
                .build()
        return item to episode.resumeAtSec
    }

    /** Continuous play: the next episode from Up Next, skipping any that cannot play. */
    private suspend fun playNextFromQueue() {
        val (next, playable) =
            takeNextPlayable(queue::popNext) { ref ->
                resolve(MediaIds.encode(ref)).also {
                    if (it ==
                        null
                    ) {
                        log.w("up next: skipped %s, it cannot play", ref.guid)
                    }
                }
            } ?: return
        val (item, resumeSec) = playable
        log.i("up next: %s", next.guid)
        player.setMediaItem(item, resumeSec * 1000)
        player.prepare()
        player.play()
    }

    /** Feeds the recorder and applies per-show speed. */
    private inner class PlayerEvents : Player.Listener {
        override fun onMediaItemTransition(
            mediaItem: MediaItem?,
            reason: Int,
        ) {
            val ref = mediaItem?.mediaId?.let(MediaIds::decode) ?: return
            mediaItem.mediaMetadata.extras
                ?.getDouble(EXTRA_SPEED, 0.0)
                ?.takeIf { it > 0 }
                ?.let { player.setPlaybackSpeed(it.toFloat()) }
            scope.launch { recorder.started(ref) }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            val position = player.currentPosition
            val duration = player.durationOrNull()
            val ended = player.playbackState == Player.STATE_ENDED
            scope.launch {
                if (ended) recorder.ended(duration) else recorder.playingChanged(isPlaying, position, duration)
            }
        }

        override fun onPlaybackStateChanged(playbackState: Int) {
            if (playbackState != Player.STATE_ENDED) return
            val duration = player.durationOrNull()
            // "Sleep at the end of the episode" means stop here, not go on to Up Next.
            val stopHere = SleepTimer.setting.value == SleepSetting.EndOfEpisode
            if (stopHere) SleepTimer.set(SleepSetting.Off)
            scope.launch {
                recorder.ended(duration)
                if (!stopHere) playNextFromQueue()
            }
        }

        override fun onPlayWhenReadyChanged(
            playWhenReady: Boolean,
            reason: Int,
        ) {
            if (reason == Player.PLAY_WHEN_READY_CHANGE_REASON_END_OF_MEDIA_ITEM) SleepTimer.set(SleepSetting.Off)
        }
    }

    /**
     * Controllers send only media ids. Each is resolved from the library, which
     * gives the audio URL, the metadata for the notification, and where to start.
     * Media3 marks these overrides "unstable"; they are its documented hooks.
     */
    @OptIn(UnstableApi::class)
    private inner class SessionCallback : MediaSession.Callback {
        /**
         * The service is exported so the system's controls (notification, lock
         * screen, Bluetooth, later Android Auto) can reach it; other apps cannot.
         */
        override fun onConnect(
            session: MediaSession,
            controller: MediaSession.ControllerInfo,
        ): MediaSession.ConnectionResult {
            if (controller.packageName == packageName ||
                controller.isTrusted
            ) {
                return super.onConnect(session, controller)
            }
            log.w("refused a player connection from %s", controller.packageName)
            return MediaSession.ConnectionResult.reject()
        }

        override fun onSetMediaItems(
            mediaSession: MediaSession,
            controller: MediaSession.ControllerInfo,
            mediaItems: MutableList<MediaItem>,
            startIndex: Int,
            startPositionMs: Long,
        ): ListenableFuture<MediaSession.MediaItemsWithStartPosition> {
            val future = SettableFuture.create<MediaSession.MediaItemsWithStartPosition>()
            val leavingAt = player.currentPosition
            val leavingDuration = player.durationOrNull()
            scope.launch {
                recorder.leaving(leavingAt, leavingDuration) // save the episode being replaced
                val resolved = mediaItems.mapNotNull { resolve(it.mediaId) }
                // An episode started by hand leaves Up Next.
                mediaItems.mapNotNull { MediaIds.decode(it.mediaId) }.forEach { queue.remove(it) }
                if (resolved.isEmpty()) {
                    future.setException(IllegalArgumentException("no playable episode in $mediaItems"))
                    return@launch
                }
                val index = if (startIndex == C.INDEX_UNSET) 0 else startIndex.coerceIn(resolved.indices)
                val start =
                    if (startPositionMs != C.TIME_UNSET) {
                        startPositionMs
                    } else {
                        resolved[index].second * 1000
                    }
                future.set(MediaSession.MediaItemsWithStartPosition(resolved.map { it.first }, index, start))
            }
            return future
        }

        override fun onAddMediaItems(
            mediaSession: MediaSession,
            controller: MediaSession.ControllerInfo,
            mediaItems: MutableList<MediaItem>,
        ): ListenableFuture<MutableList<MediaItem>> {
            val future = SettableFuture.create<MutableList<MediaItem>>()
            scope.launch { future.set(mediaItems.mapNotNull { resolve(it.mediaId)?.first }.toMutableList()) }
            return future
        }
    }

    /** The recorder's writes go to the listening repository. */
    private class RepositorySink(
        private val listening: ListeningRepository,
    ) : ListeningSink {
        override suspend fun saveProgress(
            ref: EpisodeRef,
            positionSec: Long,
            durationSec: Long?,
            played: Boolean,
        ) = listening.saveProgress(ref.podcastId, ref.guid, positionSec, durationSec, played)

        override suspend fun recordListening(
            ref: EpisodeRef,
            startedAtMillis: Long,
            listenedSec: Long,
            completed: Boolean,
        ) = listening.recordListening(ref.podcastId, ref.guid, startedAtMillis, listenedSec, completed)
    }

    companion object {
        const val SEEK_BACK_MS = 15_000L
        const val SEEK_FORWARD_MS = 30_000L
        private const val TICK_MS = 15_000L
        private const val EXTRA_SPEED = "sonic.speed"
    }
}
