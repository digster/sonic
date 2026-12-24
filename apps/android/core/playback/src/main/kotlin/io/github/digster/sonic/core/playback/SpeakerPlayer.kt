package io.github.digster.sonic.core.playback

import android.os.Looper
import androidx.annotation.OptIn
import androidx.media3.common.C
import androidx.media3.common.DeviceInfo
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.Player
import androidx.media3.common.SimpleBasePlayer
import androidx.media3.common.util.UnstableApi
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.MoreExecutors
import timber.log.Timber

/**
 * Plays episodes on a [Speaker], as a Media3 player: the session, and with it the
 * notification, the lock screen and the app's own controls, work as they do for the
 * phone's player.
 *
 * Media3 has such a player for Google Cast. This one exists because that one never
 * says that an episode ended (only "idle") or failed, on which Up Next, the played
 * mark and the error on screen depend, and because it holds no episode until the
 * speaker has loaded it, which would empty the player for seconds.
 *
 * The speaker has the last word: it can be paused, moved or stopped by voice, by a
 * touch, or from another phone.
 */
@OptIn(UnstableApi::class)
internal class SpeakerPlayer(
    private val speaker: Speaker,
    looper: Looper = Looper.getMainLooper(),
) : SimpleBasePlayer(looper) {
    private enum class Stage {
        /** Not made ready ([prepare]) yet. */
        WAITING,

        /** On its way to the speaker. */
        LOADING,

        /** The speaker has the episode, and its status counts. */
        LOADED,

        /** The speaker let go of the episode while it was not at its end; Play loads it again. */
        PARKED,
        ENDED,
        FAILED,
    }

    private var stage = Stage.WAITING
    private var item: MediaItem? = null

    /** A new one for every episode set, so that setting the same one again counts as a change. */
    private var uid = Any()
    private var wantsToPlay = false
    private var speed = 1f

    /** Where the episode is while the speaker does not say: before it has loaded, and after it let go. */
    private var placeMs = 0L
    private var durationMs: Long? = null

    /** The speaker's word on the length, else the feed's. */
    private val length get() = durationMs ?: item?.mediaMetadata?.durationMs

    /** How long the speaker says the audio is. Before that, [getDuration] is what the feed claims. */
    val measuredDurationMs: Long? get() = durationMs

    /** Where the speaker last gave up and was given the episode once more; null when it has not. */
    private var gaveUpAtMs: Long? = null

    /** Why it does not play. Kept, as a new one would be told as a new error each time. */
    private var failure: PlaybackException? = null

    /** Counts the loads, so an answer to an older one is known as such. */
    private var loads = 0
    private val log get() = Timber.tag("sonic.player")

    init {
        speaker.onChange = {
            follow()
            invalidateState()
        }
    }

    /** Takes over what the speaker says. */
    private fun follow() {
        if (stage != Stage.LOADED) return
        val status = speaker.status()
        when (status.phase) {
            SpeakerStatus.Phase.PLAYING -> {
                wantsToPlay = true
            }

            SpeakerStatus.Phase.PAUSED -> {
                wantsToPlay = false
            }

            // Still what it was asked to be.
            SpeakerStatus.Phase.BUFFERING -> {}

            SpeakerStatus.Phase.ENDED -> {
                stage = Stage.ENDED
                placeMs = length ?: placeMs
                return
            }

            SpeakerStatus.Phase.FAILED -> {
                placeMs = status.positionMs
                val gaveUpBefore = gaveUpAtMs
                if (gaveUpBefore == null || placeMs - gaveUpBefore > GETS_ON_MS) {
                    log.w("the speaker gave up at %d ms; it is given the episode once more", placeMs)
                    gaveUpAtMs = placeMs
                    load()
                } else {
                    fail()
                }
                return
            }

            SpeakerStatus.Phase.IDLE -> {
                log.i("stopped on the speaker")
                placeMs = status.positionMs
                stage = Stage.PARKED
                wantsToPlay = false
                return
            }
        }
        placeMs = status.positionMs
        durationMs = status.durationMs ?: durationMs
        speed = status.speed
    }

    /** Hands the episode to the speaker, at the place and speed it should have. */
    private fun load(): ListenableFuture<*> {
        val media = item?.let(::mediaOf) ?: return Futures.immediateVoidFuture()
        stage = Stage.LOADING
        val load = ++loads
        val (startMs, plays, atSpeed) = Triple(placeMs, wantsToPlay, speed)
        speaker.load(media, startMs, plays, atSpeed).addListener({
            if (load == loads && stage == Stage.LOADING) loaded(startMs, plays, atSpeed)
        }, MoreExecutors.directExecutor())
        // The state says "buffering" by itself: nothing has to wait for the answer.
        return Futures.immediateVoidFuture()
    }

    /** The speaker has answered; wishes that came while it loaded are passed on. */
    private fun loaded(
        startMs: Long,
        plays: Boolean,
        atSpeed: Float,
    ) {
        val phase = speaker.status().phase
        if (phase == SpeakerStatus.Phase.FAILED || phase == SpeakerStatus.Phase.IDLE) {
            fail()
        } else {
            stage = Stage.LOADED
            // Noted first: with each command the speaker may speak up about the ones before.
            val wishes = Triple(placeMs, speed, wantsToPlay)
            val (toMs, toSpeed, toPlay) = wishes
            if (toMs != startMs) speaker.seekTo(toMs)
            if (toSpeed != atSpeed) speaker.setSpeed(toSpeed)
            if (toPlay != plays) {
                if (toPlay) {
                    speaker.play()
                } else {
                    speaker.pause()
                }
            }
            if (wishes == Triple(startMs, atSpeed, plays)) follow() else wantsToPlay = toPlay
        }
        invalidateState()
    }

    /** The speaker says no more than that it could not: the reason stays general ([PlaybackProblem.OTHER]). */
    private fun fail() {
        log.w("the speaker cannot play %s", item?.mediaId)
        stage = Stage.FAILED
        failure = PlaybackException("the speaker could not play it", null, PlaybackException.ERROR_CODE_REMOTE_ERROR)
    }

    private fun mediaOf(item: MediaItem): SpeakerMedia? {
        val audio = item.localConfiguration ?: return null
        val about = item.mediaMetadata
        return SpeakerMedia(
            mediaId = item.mediaId,
            url = audio.uri.toString(),
            type = audio.mimeType ?: DEFAULT_TYPE,
            title = about.title?.toString(),
            show = about.artist?.toString(),
            artworkUrl = about.artworkUri?.toString(),
        )
    }

    override fun getState(): State {
        val state =
            State
                .Builder()
                .setAvailableCommands(COMMANDS)
                .setPlayWhenReady(wantsToPlay, Player.PLAY_WHEN_READY_CHANGE_REASON_USER_REQUEST)
                .setPlaybackParameters(PlaybackParameters(speed))
                .setDeviceInfo(
                    DeviceInfo
                        .Builder(DeviceInfo.PLAYBACK_TYPE_REMOTE)
                        .setMaxVolume(Speaker.VOLUME_STEPS)
                        .setRoutingControllerId(speaker.routingId)
                        .build(),
                ).setDeviceVolume(speaker.volume.coerceIn(0, Speaker.VOLUME_STEPS))
                .setIsDeviceMuted(speaker.isMuted)
        val item = item ?: return state.setPlaybackState(Player.STATE_IDLE).build()
        state.setPlaylist(
            listOf(
                MediaItemData
                    .Builder(uid)
                    .setMediaItem(item)
                    .setDurationUs(length?.times(1000) ?: C.TIME_UNSET)
                    .setIsSeekable(true)
                    .build(),
            ),
        )
        if (stage == Stage.LOADED) {
            state.setContentPositionMs { speaker.status().positionMs }
        } else {
            state.setContentPositionMs(placeMs)
        }
        return state
            .setPlaybackState(
                when (stage) {
                    Stage.WAITING, Stage.FAILED -> Player.STATE_IDLE
                    Stage.LOADING -> Player.STATE_BUFFERING
                    Stage.ENDED -> Player.STATE_ENDED
                    Stage.PARKED -> Player.STATE_READY
                    Stage.LOADED -> if (isBuffering()) Player.STATE_BUFFERING else Player.STATE_READY
                },
            ).setPlayerError(failure.takeIf { stage == Stage.FAILED })
            .build()
    }

    private fun isBuffering() = speaker.status().phase == SpeakerStatus.Phase.BUFFERING

    override fun handleSetMediaItems(
        mediaItems: List<MediaItem>,
        startIndex: Int,
        startPositionMs: Long,
    ): ListenableFuture<*> {
        val wasReady = stage != Stage.WAITING && stage != Stage.FAILED
        item = mediaItems.getOrNull(if (startIndex == C.INDEX_UNSET) 0 else startIndex)
        uid = Any()
        placeMs = if (startPositionMs == C.TIME_UNSET) 0 else startPositionMs
        durationMs = null
        gaveUpAtMs = null
        stage = Stage.WAITING
        loads++ // an answer to the last load is about another episode
        // As the phone's player: one that was ready goes straight on with the new episode.
        return if (wasReady && item != null) load() else Futures.immediateVoidFuture()
    }

    override fun handlePrepare(): ListenableFuture<*> =
        if (stage == Stage.WAITING || stage == Stage.FAILED) load() else Futures.immediateVoidFuture()

    override fun handleSetPlayWhenReady(playWhenReady: Boolean): ListenableFuture<*> {
        wantsToPlay = playWhenReady
        return when (stage) {
            Stage.LOADED -> if (playWhenReady) speaker.play() else speaker.pause()

            Stage.PARKED -> if (playWhenReady) load() else Futures.immediateVoidFuture()

            // Loading takes it along; at its end only a jump makes it play again.
            Stage.WAITING, Stage.LOADING, Stage.ENDED, Stage.FAILED -> Futures.immediateVoidFuture()
        }
    }

    override fun handleSeek(
        mediaItemIndex: Int,
        positionMs: Long,
        seekCommand: Int,
    ): ListenableFuture<*> {
        placeMs = if (positionMs == C.TIME_UNSET) 0 else positionMs
        return when (stage) {
            Stage.LOADED -> {
                speaker.seekTo(placeMs)
            }

            // The speaker forgets an episode it has finished.
            Stage.ENDED -> {
                stage = Stage.PARKED
                if (wantsToPlay) load() else Futures.immediateVoidFuture()
            }

            Stage.WAITING, Stage.LOADING, Stage.PARKED, Stage.FAILED -> {
                Futures.immediateVoidFuture()
            }
        }
    }

    override fun handleSetPlaybackParameters(playbackParameters: PlaybackParameters): ListenableFuture<*> {
        speed = playbackParameters.speed.coerceIn(Speaker.SPEEDS)
        return if (stage == Stage.LOADED) speaker.setSpeed(speed) else Futures.immediateVoidFuture()
    }

    override fun handleStop(): ListenableFuture<*> {
        val wasLoaded = stage == Stage.LOADED
        if (wasLoaded) placeMs = speaker.status().positionMs
        stage = Stage.WAITING
        loads++
        return if (wasLoaded) speaker.pause() else Futures.immediateVoidFuture()
    }

    override fun handleRelease(): ListenableFuture<*> {
        speaker.onChange = {}
        return Futures.immediateVoidFuture()
    }

    override fun handleSetDeviceVolume(
        deviceVolume: Int,
        flags: Int,
    ): ListenableFuture<*> = changeVolume(deviceVolume)

    override fun handleIncreaseDeviceVolume(flags: Int): ListenableFuture<*> = changeVolume(speaker.volume + 1)

    override fun handleDecreaseDeviceVolume(flags: Int): ListenableFuture<*> = changeVolume(speaker.volume - 1)

    private fun changeVolume(to: Int): ListenableFuture<*> {
        speaker.volume = to.coerceIn(0, Speaker.VOLUME_STEPS)
        return Futures.immediateVoidFuture()
    }

    override fun handleSetDeviceMuted(
        muted: Boolean,
        flags: Int,
    ): ListenableFuture<*> {
        speaker.isMuted = muted
        return Futures.immediateVoidFuture()
    }

    private companion object {
        /** Playing this much further, it was not the same trouble again. */
        const val GETS_ON_MS = 10_000L

        /** What an episode is when its feed does not say. */
        const val DEFAULT_TYPE = "audio/mpeg"

        /** One episode at a time: what comes next is Sonic's Up Next, not a playlist of the player's. */
        val COMMANDS: Player.Commands =
            Player.Commands
                .Builder()
                .addAll(
                    Player.COMMAND_PLAY_PAUSE,
                    Player.COMMAND_PREPARE,
                    Player.COMMAND_STOP,
                    Player.COMMAND_SEEK_TO_DEFAULT_POSITION,
                    Player.COMMAND_SEEK_IN_CURRENT_MEDIA_ITEM,
                    Player.COMMAND_SEEK_TO_MEDIA_ITEM,
                    Player.COMMAND_SEEK_BACK,
                    Player.COMMAND_SEEK_FORWARD,
                    Player.COMMAND_SET_SPEED_AND_PITCH,
                    Player.COMMAND_GET_CURRENT_MEDIA_ITEM,
                    Player.COMMAND_GET_TIMELINE,
                    Player.COMMAND_GET_METADATA,
                    Player.COMMAND_SET_MEDIA_ITEM,
                    Player.COMMAND_GET_DEVICE_VOLUME,
                    Player.COMMAND_SET_DEVICE_VOLUME_WITH_FLAGS,
                    Player.COMMAND_ADJUST_DEVICE_VOLUME_WITH_FLAGS,
                    Player.COMMAND_RELEASE,
                ).build()
    }
}
