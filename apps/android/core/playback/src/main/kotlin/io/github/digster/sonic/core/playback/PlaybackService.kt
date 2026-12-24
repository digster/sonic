package io.github.digster.sonic.core.playback

import android.app.PendingIntent
import android.content.Intent
import android.os.PowerManager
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
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.CommandButton
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import io.github.digster.sonic.core.data.DigestRepository
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.QueueRepository
import io.github.digster.sonic.core.data.ShowSettings
import io.github.digster.sonic.core.data.chapters.ChaptersRepository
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
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.collectLatest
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

    /** The phone's own player; [player] is the one in use. */
    private lateinit var phonePlayer: ExoPlayer
    private lateinit var phone: Output
    private lateinit var output: Output
    private lateinit var speakers: Speakers
    private val player: Player get() = output.player
    private lateinit var recorder: PlaybackRecorder
    private lateinit var listening: ListeningRepository
    private lateinit var queue: QueueRepository
    private lateinit var chapters: ChaptersRepository
    private lateinit var digests: DigestRepository
    private var session: MediaSession? = null
    private var sleepJob: Job? = null

    /** The skip lengths in Settings; read by [SkippingPlayer] on each skip. */
    @Volatile private var skips = SkipLengths()

    /** The speed of shows that have none of their own. */
    @Volatile private var generalSpeed = 1.0

    /** The settings of the show in the player. */
    @Volatile private var show = ShowSettings()

    /** Keeps the phone awake for what a speaker's player needs of it: the skips, the sleep timer, Up Next. */
    private val castingLock by lazy {
        getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "sonic:casting")
            .apply { setReferenceCounted(false) }
    }

    /** The show in the player, so its settings are followed while it is there. */
    private val showId = MutableStateFlow<String?>(null)

    /** The episode in the player, whose chapters its show may skip. */
    private val playing = MutableStateFlow<EpisodeRef?>(null)

    /**
     * How long the audio in the player is, once the player has found out. What the feed
     * claims does not count: whether a digest's times hold hangs on this.
     */
    private val audioMs = MutableStateFlow<Long?>(null)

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
        digests = environment.digests
        recorder = PlaybackRecorder(RepositorySink(listening), System::currentTimeMillis)
        speakers = environment.speakers
        phonePlayer =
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
                .setMediaSourceFactory(DefaultMediaSourceFactory(episodeAudio(this)))
                .build()
        phone = Output(phonePlayer, PhonePlaces(phonePlayer))
        output = phone
        phone.attach()
        session =
            MediaSession
                .Builder(this, controlled(phone))
                .setCallback(SessionCallback())
                .setMediaButtonPreferences(skipButtons(skips))
                .apply { sessionActivity()?.let(::setSessionActivity) }
                .build()
        scope.launch { tickWhilePlaying() }
        scope.launch { SleepTimer.setting.collect(::applySleep) }
        scope.launch { environment.synced.collect { output.syncedPlace.follow() } }
        // Whoever changes them (the player's speed button, the show's page, sync), the
        // player keeps in step with the general speed and its show's settings.
        scope.launch {
            environment.speed.collect {
                generalSpeed = it
                take(show)
            }
        }
        scope.launch { followShow() }
        scope.launch { followSkips(environment.skipsAds) }
        scope.launch {
            environment.sound.collect {
                phonePlayer.skipSilenceEnabled = it.trimSilence
                voiceBoost.enabled = it.voiceBoost
            }
        }
        scope.launch {
            environment.skipLengths.collect {
                skips = it
                session?.setMediaButtonPreferences(skipButtons(it))
            }
        }
        speakers.start()
        scope.launch { followOutput() }
    }

    /**
     * A player with what listens to it: the phone's own, or a speaker's. One is
     * in use at a time, and only that one is listened to.
     */
    private inner class Output(
        val player: Player,
        places: Places,
        val speaker: Speaker? = null,
    ) {
        val syncedPlace =
            SyncedPlace(player) { mediaId ->
                recorder.settle() // a pause just before this is in the library first
                resolve(mediaId, this)?.let { SyncedPlace.Place(it.startAtSec, it.introEndSec) }
            }
        val outro = OutroSkip(player, places) { finishEarly("outro") }
        val chapterSkipper =
            ChapterSkipper(
                player,
                places,
                outroStartMs = { show.trim.outroStart(player.durationOrNull()?.div(1000))?.times(1000) },
                stopsAt = { SleepTimer.setting.value == SleepSetting.EndOfChapter && chapterStop == it },
                onSkip = { range, fromMs ->
                    // A chapter that the show skips is the listener's own rule; an ad may be no ad.
                    val isAd =
                        DigestInPlay.state.value.ads
                            .any { it.startMs in range }
                    if (isAd) DigestInPlay.skipped(SkippedAd(fromMs, range.endMs!!))
                },
                onFinish = { finishEarly("last chapters") },
            )
        private val listeners =
            listOfNotNull(
                places as? Player.Listener, // first: the others plan by it
                PlayerEvents(),
                outro,
                chapterSkipper,
                // Only the phone plays files.
                if (speaker == null) MissingFileRecovery(player, scope) { resolve(it, this)?.item } else null,
            )

        fun attach() = listeners.forEach(player::addListener)

        fun detach() = listeners.forEach(player::removeListener)
    }

    /** The player as the session, and so every control, sees it. */
    private fun controlled(output: Output) = SkippingPlayer(output.player, startMs = { introEndMs() }) { skips }

    /** Playback goes where the listener wants to hear it. */
    private suspend fun followOutput(): Nothing =
        speakers.output.collectLatest { chosen ->
            when (chosen) {
                is SoundOutput.On -> {
                    if (output.speaker !== chosen.speaker) {
                        val player = SpeakerPlayer(chosen.speaker)
                        moveTo(Output(player, SpeakerPlaces(player, scope), chosen.speaker), goesOn = true)
                    }
                }

                is SoundOutput.Phone -> {
                    if (output !== phone) moveTo(phone, chosen.goesOn)
                }

                // It plays on where it is until the speaker is there.
                is SoundOutput.Connecting -> {}
            }
        }

    /** Takes the episode over to [next], where it goes on from the same place, playing if it was and [goesOn]. */
    private suspend fun moveTo(
        next: Output,
        goesOn: Boolean,
    ) {
        val old = output
        val from = old.player
        // Looked up before anything stops. Another episode may start meanwhile.
        var mediaId: String?
        var episode: Resolved?
        do {
            mediaId = from.currentMediaItem?.mediaId
            episode = mediaId?.let { resolve(it, next) }
        } while (mediaId != from.currentMediaItem?.mediaId)

        val position = from.currentPosition
        val duration = from.durationOrNull()
        // Also one that could not be played there: it is tried here.
        val isUnderWay =
            from.playbackState == Player.STATE_READY ||
                from.playbackState == Player.STATE_BUFFERING ||
                from.playerError != null
        val plays = goesOn && isUnderWay && from.playWhenReady
        log.i("%s goes on on %s at %d ms", mediaId, if (next === phone) "the phone" else "a speaker", position)
        old.detach()
        // As when another episode takes over: what was heard here is one stretch, and its place is saved.
        scope.launch { recorder.leaving(position, duration) }
        from.stop()
        if (old === phone) from.clearMediaItems() else from.release()
        castingLock.release()

        next.outro.trim = show.trim
        next.chapterSkipper.skips = old.chapterSkipper.skips
        next.chapterSkipper.nextStartsAt = old.chapterSkipper.askedMs
        output = next
        audioMs.value = null // a speaker fetches audio of its own, maybe with other ads
        next.attach()
        if (episode != null) {
            // One that was over, or never begun, stays so: it starts at its beginning when played.
            // Whether it plays comes first: a speaker is told so along with the episode.
            next.player.playWhenReady = plays
            take(show)
            next.player.setMediaItem(episode.item, if (isUnderWay) position else episode.startAtSec * 1000)
            if (isUnderWay) next.player.prepare()
        }
        // Last, so that no screen sees a player without the episode.
        session?.player = controlled(next)
        applySleep(SleepTimer.setting.value)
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
        if (output !== phone) {
            speakers.disconnect(goesOn = false) // nobody is left to look after it
            output.player.release()
        }
        phonePlayer.release()
        castingLock.release()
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
            // A speaker that finds the length to be what it was claimed to be makes no event of it.
            audioMs.value = measuredMs()
            delay(TICK_MS)
            if (!player.isPlaying) continue
            stayAwake()
            recorder.tick(player.currentPosition, player.durationOrNull())
        }
    }

    /**
     * The phone's player keeps the phone awake itself. While a speaker plays, this
     * does, a little longer than until the next call.
     */
    private fun stayAwake() {
        if (output.speaker != null && player.isPlaying) castingLock.acquire(TICK_MS * 4) else castingLock.release()
    }

    /**
     * Fades the phone's sound. A speaker's volume is left alone: it belongs to the
     * room, and every step would be a message over the network.
     */
    private fun fadeTo(volume: Float) {
        phonePlayer.volume = if (output === phone) volume else 1f
    }

    // pauseAtEndOfMediaItems (for "end of episode") is also one of Media3's "unstable" APIs.
    @OptIn(UnstableApi::class)
    private fun applySleep(setting: SleepSetting) {
        sleepJob?.cancel()
        fadeTo(1f)
        phonePlayer.pauseAtEndOfMediaItems = setting == SleepSetting.EndOfEpisode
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
                    fadeTo(SleepTimer.volume(remaining))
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
                fadeTo(SleepTimer.volume((remaining / player.playbackParameters.speed).toLong()))
            }
            delay(250)
        }
    }

    /** Finds where the chapter playing now ends; called when the sleep is set and after a seek. */
    @OptIn(UnstableApi::class)
    private suspend fun updateChapterStop() {
        val ref = player.currentMediaItem?.mediaId?.let(MediaIds::decode)
        val known =
            if (ref == null) {
                emptyList()
            } else {
                chapters.get(ref).ifEmpty {
                    digests
                        .get(ref)
                        ?.takeIf { it.fits(measuredMs()) }
                        ?.chapters
                        .orEmpty()
                }
            }
        if (known.isEmpty()) {
            // Offered only with chapters; without them it means nothing, so it turns itself off.
            SleepTimer.set(SleepSetting.Off)
            return
        }
        chapterStop = Chapters.nextStart(known, player.currentPosition)
        phonePlayer.pauseAtEndOfMediaItems = chapterStop == null
        fadeTo(1f)
    }

    private fun measuredMs(): Long? =
        when (val here = player) {
            is SpeakerPlayer -> here.measuredDurationMs
            else -> here.durationOrNull()
        }

    private fun Player.durationOrNull(): Long? = duration.takeIf { it != C.TIME_UNSET && it > 0 }

    @kotlin.OptIn(ExperimentalCoroutinesApi::class)
    private suspend fun followShow() =
        showId.flatMapLatest { id -> id?.let(listening::observeShowSettings) ?: emptyFlow() }.collect(::take)

    /**
     * What is skipped changes with the chapters, which can arrive while the episode plays,
     * with the show's rules, and with the episode's digest, whose ads and chapters count
     * once the audio is known to be as long as what the Mac listened to.
     */
    @kotlin.OptIn(ExperimentalCoroutinesApi::class)
    private suspend fun followSkips(skipsAds: Flow<Boolean>) =
        playing
            .flatMapLatest { ref ->
                if (ref == null) return@flatMapLatest emptyFlow()
                combine(
                    chapters.observe(ref),
                    listening.observeShowSettings(ref.podcastId),
                    digests.observe(ref),
                    audioMs,
                    skipsAds,
                ) { known, settings, digest, length, skipping ->
                    val here = digest?.takeIf { it.fits(length) }
                    DigestInPlay.use(ref, here)
                    val skips = ChapterSkips.of(settings.skipChapters, known.ifEmpty { here?.chapters.orEmpty() })
                    if (skipping && here != null && length != null) skips.adding(here.ads, length) else skips
                }
            }.collect { output.chapterSkipper.skips = it }

    /** Plays by these settings: the speed now, the skips from here on. */
    private fun take(settings: ShowSettings) {
        show = settings
        output.outro.trim = settings.trim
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

    /** The playable item, where it starts and its show's settings, or null if it cannot play on [output]. */
    private suspend fun resolve(
        mediaId: String,
        output: Output = this.output,
    ): Resolved? {
        val ref = MediaIds.decode(mediaId) ?: return null
        val episode = listening.playable(ref.podcastId, ref.guid) ?: return null
        val isForSpeaker = output.speaker != null
        // A speaker fetches the audio itself: it cannot read a downloaded file on this phone.
        val address = if (isForSpeaker) AudioClient.forSpeaker(episode.streamUrl ?: return null) else episode.audioUrl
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
                .setUri(address)
                // The phone's player finds out by itself, and is right more often than feeds are.
                .setMimeType(episode.audioType.takeIf { isForSpeaker })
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
            output.chapterSkipper.moveTo(introEndMs())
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
            if (playing.value != ref) { // what there is belongs to the last episode
                output.chapterSkipper.skips = ChapterSkips.NONE
                audioMs.value = null
                DigestInPlay.use(ref, null)
            }
            playing.value = ref
            scope.launch { recorder.started(ref) }
            // The chapters file, if the feed names one; the screens show it from the database.
            scope.launch { chapters.ensure(ref) }
            if (SleepTimer.setting.value == SleepSetting.EndOfChapter) scope.launch { updateChapterStop() }
        }

        /** The player learns the audio's length with its timeline, a speaker's some time after. */
        override fun onEvents(
            player: Player,
            events: Player.Events,
        ) {
            audioMs.value = measuredMs()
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
            val synced = output.syncedPlace.isOwnJump(newPosition.positionMs)
            output.chapterSkipper.jumped(newPosition.positionMs, byListener = !synced)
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
            stayAwake()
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
                output.chapterSkipper.nextStartsAt = startPositionMs.takeIf { it != C.TIME_UNSET }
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
