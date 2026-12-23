package io.github.digster.sonic.core.playback

import android.app.PendingIntent
import android.content.Intent
import androidx.annotation.OptIn
import androidx.core.net.toUri
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.CommandButton
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.QueueRepository
import io.github.digster.sonic.core.data.ShowSettings
import io.github.digster.sonic.core.data.chapters.ChaptersRepository
import io.github.digster.sonic.core.data.download.EpisodeDownloader
import io.github.digster.sonic.core.data.network.AudioClient
import io.github.digster.sonic.core.model.ChapterSkips
import io.github.digster.sonic.core.model.Chapters
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flatMapLatest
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
 * positions, the show's speed and skips, the listening recorder, and the sleep timer.
 */
class PlaybackService : MediaSessionService() {
    private val scope = MainScope()
    private lateinit var player: ExoPlayer
    private lateinit var recorder: PlaybackRecorder
    private lateinit var listening: ListeningRepository
    private lateinit var queue: QueueRepository
    private lateinit var chapters: ChaptersRepository
    private lateinit var syncedPlace: SyncedPlace
    private var session: MediaSession? = null
    private var sleepJob: Job? = null

    /** The skip lengths in Settings; read by [SkippingPlayer] on each skip. */
    @Volatile private var skips = SkipLengths()

    /** The speed of shows that have none of their own. */
    @Volatile private var generalSpeed = 1.0

    /** The settings of the show in the player. */
    @Volatile private var show = ShowSettings()
    private lateinit var outro: OutroSkip
    private lateinit var chapterSkipper: ChapterSkipper

    /** The show in the player, so its settings are followed while it is there. */
    private val showId = MutableStateFlow<String?>(null)

    /** The episode in the player, whose chapters its show may skip. */
    private val playing = MutableStateFlow<EpisodeRef?>(null)

    /** Where "end of chapter" stops: the next chapter's start; null in the last chapter (it stops at the end). */
    private var chapterStop: Long? = null

    @get:OptIn(UnstableApi::class)
    private val voiceBoost by lazy { VoiceBoostProcessor() }

    private val log get() = Timber.tag("sonic.player")

    // Media3 marks media button preferences "unstable" (they may still change); they are
    // its documented way to put 15/30-second skips in the notification and on the lock screen.
    @OptIn(UnstableApi::class)
    override fun onCreate() {
        super.onCreate()
        val environment = (application as PlaybackEnvironment.Provider).playbackEnvironment
        listening = environment.listening
        queue = environment.queue
        chapters = environment.chapters
        recorder = PlaybackRecorder(RepositorySink(listening), System::currentTimeMillis)
        player =
            ExoPlayer
                .Builder(this, SoundRenderersFactory(this, voiceBoost))
                .setAudioAttributes(
                    AudioAttributes
                        .Builder()
                        .setUsage(C.USAGE_MEDIA)
                        .setContentType(C.AUDIO_CONTENT_TYPE_SPEECH)
                        .build(),
                    // handleAudioFocus =
                    true,
                ).setHandleAudioBecomingNoisy(true) // pause when headphones come out
                .setWakeMode(C.WAKE_MODE_NETWORK)
                .setMediaSourceFactory(DefaultMediaSourceFactory(audioSource()))
                .build()
        syncedPlace =
            SyncedPlace(player) { mediaId ->
                recorder.settle() // a pause just before this is in the library first
                resolve(mediaId)?.let { SyncedPlace.Place(it.startAtSec, it.introEndSec) }
            }
        outro = OutroSkip(player) { finishEarly("outro") }
        chapterSkipper =
            ChapterSkipper(
                player,
                outroStartMs = { show.trim.outroStart(player.durationOrNull()?.div(1000))?.times(1000) },
                stopsAt = { SleepTimer.setting.value == SleepSetting.EndOfChapter && chapterStop == it },
                onFinish = { finishEarly("last chapters") },
            )
        player.addListener(PlayerEvents())
        player.addListener(outro)
        player.addListener(chapterSkipper)
        player.addListener(MissingFileRecovery(player, scope) { resolve(it)?.item })
        session =
            MediaSession
                .Builder(this, SkippingPlayer(player, startMs = { introEndMs() }) { skips })
                .setCallback(SessionCallback())
                .setMediaButtonPreferences(skipButtons(skips))
                .apply { sessionActivity()?.let(::setSessionActivity) }
                .build()
        scope.launch { tickWhilePlaying() }
        scope.launch { SleepTimer.setting.collect(::applySleep) }
        scope.launch { environment.synced.collect { syncedPlace.follow() } }
        // Whoever changes them (the player's speed button, the show's page, sync), the
        // player keeps in step with the general speed and its show's settings.
        scope.launch {
            environment.speed.collect {
                generalSpeed = it
                take(show)
            }
        }
        scope.launch { followShow() }
        scope.launch { followSkips() }
        scope.launch {
            environment.sound.collect {
                player.skipSilenceEnabled = it.trimSilence
                voiceBoost.enabled = it.voiceBoost
            }
        }
        scope.launch {
            environment.skipLengths.collect {
                skips = it
                session?.setMediaButtonPreferences(skipButtons(it))
            }
        }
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

    /**
     * The skips in the notification, the lock screen and the car, with the
     * lengths in Settings; Media3 has icons with 5, 10, 15 and 30 in them, and
     * a plain arrow for other lengths.
     */
    @OptIn(UnstableApi::class)
    private fun skipButtons(lengths: SkipLengths): ImmutableList<CommandButton> =
        ImmutableList.of(
            CommandButton
                .Builder(SKIP_BACK_ICONS[lengths.backSec] ?: CommandButton.ICON_SKIP_BACK)
                .setPlayerCommand(Player.COMMAND_SEEK_BACK)
                .setDisplayName("Back ${lengths.backSec} seconds")
                .setSlots(CommandButton.SLOT_BACK)
                .build(),
            CommandButton
                .Builder(SKIP_FORWARD_ICONS[lengths.forwardSec] ?: CommandButton.ICON_SKIP_FORWARD)
                .setPlayerCommand(Player.COMMAND_SEEK_FORWARD)
                .setDisplayName("Forward ${lengths.forwardSec} seconds")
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
        if (setting == SleepSetting.EndOfChapter) {
            sleepJob = scope.launch { sleepAtChapterEnd() }
            return
        }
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

    /**
     * "End of chapter": pauses where the chapter playing ends, fading out over
     * the last seconds as the timed sleep does. In the last chapter that is the
     * episode's end, which Media3 stops at by itself.
     */
    @OptIn(UnstableApi::class)
    private suspend fun sleepAtChapterEnd() {
        updateChapterStop()
        while (scope.isActive) {
            val stop = chapterStop
            if (stop != null) {
                val remaining = stop - player.currentPosition
                if (remaining <= 0) {
                    player.pause()
                    log.i("sleep timer: paused at the end of a chapter")
                    SleepTimer.set(SleepSetting.Off)
                    return
                }
                // The fade follows listening time, so a faster speed fades sooner in the file.
                player.volume = SleepTimer.volume((remaining / player.playbackParameters.speed).toLong())
            }
            delay(250)
        }
    }

    /** Finds where the chapter playing now ends; called when the sleep is set and after a seek. */
    @OptIn(UnstableApi::class)
    private suspend fun updateChapterStop() {
        val ref = player.currentMediaItem?.mediaId?.let(MediaIds::decode)
        val known = if (ref == null) emptyList() else chapters.get(ref)
        if (known.isEmpty()) {
            // Offered only with chapters; without them it means nothing, so it turns itself off.
            SleepTimer.set(SleepSetting.Off)
            return
        }
        chapterStop = Chapters.nextStart(known, player.currentPosition)
        player.pauseAtEndOfMediaItems = chapterStop == null
        player.volume = 1f
    }

    private fun Player.durationOrNull(): Long? = duration.takeIf { it != C.TIME_UNSET && it > 0 }

    @kotlin.OptIn(ExperimentalCoroutinesApi::class)
    private suspend fun followShow() =
        showId.flatMapLatest { id -> id?.let(listening::observeShowSettings) ?: emptyFlow() }.collect(::take)

    /** The chapters to skip change with the chapters, which can arrive while the episode plays, and with the rules. */
    @kotlin.OptIn(ExperimentalCoroutinesApi::class)
    private suspend fun followSkips() =
        playing
            .flatMapLatest { ref ->
                if (ref == null) return@flatMapLatest emptyFlow()
                combine(chapters.observe(ref), listening.observeShowSettings(ref.podcastId)) { known, settings ->
                    ChapterSkips.of(settings.skipChapters, known)
                }
            }.collect { chapterSkipper.skips = it }

    /** Plays by these settings: the speed now, the skips from here on. */
    private fun take(settings: ShowSettings) {
        show = settings
        outro.trim = settings.trim
        val speed = (settings.playbackSpeed ?: generalSpeed).toFloat()
        if (player.playbackParameters.speed != speed) player.setPlaybackSpeed(speed)
    }

    private fun introEndMs(): Long = show.trim.introEnd(player.durationOrNull()?.div(1000)) * 1000

    /** An episode ready to play. */
    private class Resolved(
        val item: MediaItem,
        val startAtSec: Long,
        val introEndSec: Long,
        val show: ShowSettings,
    )

    /** Reads files, and streams over https at every step (AudioClient), which the default client does not. */
    private fun audioSource(): DataSource.Factory =
        DefaultDataSource.Factory(
            this,
            OkHttpDataSource
                .Factory(AudioClient.create(connectTimeoutSec = 8, readTimeoutSec = 8))
                .setUserAgent(EpisodeDownloader.USER_AGENT),
        )

    /** The playable item, where it starts and its show's settings, or null if it cannot play. */
    private suspend fun resolve(mediaId: String): Resolved? {
        val ref = MediaIds.decode(mediaId) ?: return null
        val episode = listening.playable(ref.podcastId, ref.guid) ?: return null
        val metadata =
            MediaMetadata
                .Builder()
                .setTitle(episode.title)
                .setArtist(episode.podcastTitle)
                .setAlbumTitle(episode.podcastTitle)
                .setArtworkUri(episode.artworkUrl?.toUri())
                .setDurationMs(episode.durationSec?.times(1000))
                .setMediaType(MediaMetadata.MEDIA_TYPE_PODCAST_EPISODE)
                .build()
        val item =
            MediaItem
                .Builder()
                .setMediaId(mediaId)
                .setUri(episode.audioUrl)
                .setMediaMetadata(metadata)
                .build()
        return Resolved(item, episode.startAtSec, episode.show.trim.introEnd(episode.durationSec), episode.show)
    }

    /**
     * Playing has reached the show's outro, or chapters to skip that go on to the
     * end: the episode is over. It is not moved to its real end for that, which
     * for a stream would need the network.
     */
    private fun finishEarly(skipping: String) {
        log.i("skipping the %s of %s", skipping, player.currentMediaItem?.mediaId)
        val duration = player.durationOrNull()
        scope.launch { recorder.ended(duration) } // before the pause below is heard of
        player.pause()
        episodeEnded(duration) {
            // Nothing follows: Play starts the episode over, as at its real end.
            chapterSkipper.moveTo(introEndMs())
        }
    }

    /** Records the end of the episode and goes on to Up Next; [otherwise] runs when nothing plays next. */
    private fun episodeEnded(
        duration: Long?,
        otherwise: () -> Unit = {},
    ) {
        // "Sleep at the end of the episode" means stop here, not go on to Up Next.
        val stopHere =
            SleepTimer.setting.value.let {
                it == SleepSetting.EndOfEpisode ||
                    it == SleepSetting.EndOfChapter
            }
        if (stopHere) SleepTimer.set(SleepSetting.Off)
        scope.launch {
            recorder.ended(duration)
            if (stopHere || !playNextFromQueue()) otherwise()
        }
    }

    /**
     * Continuous play: the next episode from Up Next, skipping any that cannot
     * play. False when there is none.
     */
    private suspend fun playNextFromQueue(): Boolean {
        val (next, playable) =
            takeNextPlayable(queue::popNext) { ref ->
                resolve(MediaIds.encode(ref)).also {
                    if (it ==
                        null
                    ) {
                        log.w("up next: skipped %s, it cannot play", ref.guid)
                    }
                }
            } ?: return false
        log.i("up next: %s", next.guid)
        player.setMediaItem(playable.item, playable.startAtSec * 1000)
        take(playable.show)
        player.prepare()
        player.play()
        return true
    }

    /** Feeds the recorder, and says which show is in the player. */
    private inner class PlayerEvents : Player.Listener {
        @OptIn(UnstableApi::class)
        override fun onMediaItemTransition(
            mediaItem: MediaItem?,
            reason: Int,
        ) {
            voiceBoost.startAnotherEpisode()
            val ref = mediaItem?.mediaId?.let(MediaIds::decode) ?: return
            showId.value = ref.podcastId
            if (playing.value != ref) chapterSkipper.skips = ChapterSkips.NONE // the last episode's
            playing.value = ref
            scope.launch { recorder.started(ref) }
            // The chapters file, if the feed names one; the screens show it from the database.
            scope.launch { chapters.ensure(ref) }
            if (SleepTimer.setting.value == SleepSetting.EndOfChapter) scope.launch { updateChapterStop() }
        }

        override fun onTracksChanged(tracks: Tracks) {
            val ref = player.currentMediaItem?.mediaId?.let(MediaIds::decode) ?: return
            val found = EmbeddedChapters.from(tracks)
            if (found.isNotEmpty()) scope.launch { chapters.saveEmbedded(ref, found) }
        }

        override fun onPositionDiscontinuity(
            oldPosition: Player.PositionInfo,
            newPosition: Player.PositionInfo,
            reason: Int,
        ) {
            if (reason != Player.DISCONTINUITY_REASON_SEEK) return
            // Saved at once: a jump made while paused is otherwise lost when Sonic is closed.
            // Moving to a place sync brought is not the listener's jump, and is already saved.
            val synced = syncedPlace.isOwnJump(newPosition.positionMs)
            chapterSkipper.jumped(newPosition.positionMs, byListener = !synced)
            if (!synced) {
                val duration = player.durationOrNull()
                scope.launch { recorder.seeked(newPosition.positionMs, duration) }
            }
            // A seek while "end of chapter" is set moves the stop to the chapter it lands in.
            if (SleepTimer.setting.value == SleepSetting.EndOfChapter) scope.launch { updateChapterStop() }
        }

        override fun onPlayerError(error: PlaybackException) {
            // The screens say so (LastingProblem) unless MissingFileRecovery mends it; the log has the details.
            val episode = player.currentMediaItem?.mediaId
            log.w(error, "playback of %s failed: %s", episode, error.errorCodeName)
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
            episodeEnded(player.durationOrNull())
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
                chapterSkipper.nextStartsAt = startPositionMs.takeIf { it != C.TIME_UNSET }
                val index = if (startIndex == C.INDEX_UNSET) 0 else startIndex.coerceIn(resolved.indices)
                val start =
                    if (startPositionMs != C.TIME_UNSET) {
                        startPositionMs
                    } else {
                        resolved[index].startAtSec * 1000
                    }
                // From its first moment at its show's speed, or the general one again.
                take(resolved[index].show)
                future.set(MediaSession.MediaItemsWithStartPosition(resolved.map { it.item }, index, start))
            }
            return future
        }

        override fun onAddMediaItems(
            mediaSession: MediaSession,
            controller: MediaSession.ControllerInfo,
            mediaItems: MutableList<MediaItem>,
        ): ListenableFuture<MutableList<MediaItem>> {
            val future = SettableFuture.create<MutableList<MediaItem>>()
            scope.launch { future.set(mediaItems.mapNotNull { resolve(it.mediaId)?.item }.toMutableList()) }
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
        private const val TICK_MS = 15_000L

        // Media3's numbered skip icons; other lengths get the plain arrows.
        @OptIn(UnstableApi::class)
        private val SKIP_BACK_ICONS =
            mapOf(
                5 to CommandButton.ICON_SKIP_BACK_5,
                10 to CommandButton.ICON_SKIP_BACK_10,
                15 to CommandButton.ICON_SKIP_BACK_15,
                30 to CommandButton.ICON_SKIP_BACK_30,
            )

        @OptIn(UnstableApi::class)
        private val SKIP_FORWARD_ICONS =
            mapOf(
                5 to CommandButton.ICON_SKIP_FORWARD_5,
                10 to CommandButton.ICON_SKIP_FORWARD_10,
                15 to CommandButton.ICON_SKIP_FORWARD_15,
                30 to CommandButton.ICON_SKIP_FORWARD_30,
            )
    }
}
