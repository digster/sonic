package io.github.digster.sonic.core.playback

import android.content.Context
import android.media.MediaRouter2
import androidx.core.content.ContextCompat
import androidx.core.net.toUri
import androidx.mediarouter.media.MediaRouteSelector
import androidx.mediarouter.media.MediaRouter
import com.google.android.gms.cast.Cast
import com.google.android.gms.cast.CastDevice
import com.google.android.gms.cast.CastMediaControlIntent
import com.google.android.gms.cast.MediaError
import com.google.android.gms.cast.MediaInfo
import com.google.android.gms.cast.MediaLoadRequestData
import com.google.android.gms.cast.MediaMetadata
import com.google.android.gms.cast.MediaSeekOptions
import com.google.android.gms.cast.MediaStatus
import com.google.android.gms.cast.framework.CastContext
import com.google.android.gms.cast.framework.CastOptions
import com.google.android.gms.cast.framework.CastSession
import com.google.android.gms.cast.framework.OptionsProvider
import com.google.android.gms.cast.framework.SessionManagerListener
import com.google.android.gms.cast.framework.SessionProvider
import com.google.android.gms.cast.framework.SessionTransferCallback
import com.google.android.gms.cast.framework.media.CastMediaOptions
import com.google.android.gms.cast.framework.media.RemoteMediaClient
import com.google.android.gms.common.api.PendingResult
import com.google.android.gms.common.images.WebImage
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.flowOn
import org.json.JSONObject
import timber.log.Timber
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.math.roundToInt

private val log get() = Timber.tag("sonic.cast")

/**
 * Google Cast's speakers, through Google Play services: it finds them, connects,
 * and carries the commands, so Sonic needs no permission for the local network.
 * They play with Google's own receiver (the Default Media Receiver), which needs
 * no registration. Used on the main thread.
 */
class CastSpeakers(
    private val context: Context,
) : Speakers {
    private val available = MutableStateFlow(false)
    override val isAvailable: StateFlow<Boolean> = available.asStateFlow()

    private val current = MutableStateFlow<SoundOutput>(SoundOutput.Phone())
    override val output: StateFlow<SoundOutput> = current.asStateFlow()

    private val selector by lazy {
        MediaRouteSelector
            .Builder()
            .addControlCategory(CastMediaControlIntent.categoryForCast(RECEIVER))
            .build()
    }
    private var isStarted = false
    private var cast: CastContext? = null

    /** This phone's name in the note on its episodes. A new process has nothing on a speaker, so a new name will do. */
    private val owner = UUID.randomUUID().toString()

    /** What the end of the connection means for an episode that is playing ([SoundOutput.Phone.goesOn]). */
    private var goesOnHere = false

    override fun start() {
        if (isStarted) return
        isStarted = true
        val loader = Executors.newSingleThreadExecutor()
        val loading =
            try {
                CastContext.getSharedInstance(context, loader, Options, CastOptions.Modifier.Builder().build())
            } catch (missing: RuntimeException) {
                log.w(missing, "casting is not available")
                return
            } finally {
                loader.shutdown() // what it was given still runs
            }
        loading.addOnCompleteListener(ContextCompat.getMainExecutor(context)) { task ->
            if (!task.isSuccessful) {
                log.w(task.exception, "casting is not available")
                return@addOnCompleteListener
            }
            val ready = task.result
            cast = ready
            ready.sessionManager.addSessionManagerListener(Sessions(), CastSession::class.java)
            ready.addSessionTransferCallback(Transfers())
            ready.sessionManager.currentCastSession
                ?.takeIf { it.isConnected }
                ?.let(::use)
            available.value = true
        }
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    override val found: Flow<List<SpeakerDevice>> =
        available
            .flatMapLatest { if (it) routes() else flowOf(emptyList()) }
            .distinctUntilChanged()
            .flowOn(Dispatchers.Main.immediate)

    private fun routes(): Flow<List<SpeakerDevice>> =
        callbackFlow {
            val router = MediaRouter.getInstance(context)
            val callback =
                object : MediaRouter.Callback() {
                    private fun tell(router: MediaRouter) {
                        trySend(devices(router))
                    }

                    override fun onRouteAdded(
                        router: MediaRouter,
                        route: MediaRouter.RouteInfo,
                    ) = tell(router)

                    override fun onRouteChanged(
                        router: MediaRouter,
                        route: MediaRouter.RouteInfo,
                    ) = tell(router)

                    override fun onRouteRemoved(
                        router: MediaRouter,
                        route: MediaRouter.RouteInfo,
                    ) = tell(router)
                }
            router.addCallback(
                selector,
                callback,
                MediaRouter.CALLBACK_FLAG_REQUEST_DISCOVERY or MediaRouter.CALLBACK_FLAG_PERFORM_ACTIVE_SCAN,
            )
            trySend(devices(router))
            awaitClose { router.removeCallback(callback) }
        }

    private fun castRoutes(router: MediaRouter) =
        router.routes.filter { it.isEnabled && !it.isSystemRoute && it.matchesSelector(selector) }

    private fun devices(router: MediaRouter) =
        castRoutes(router)
            .map { SpeakerDevice(it.id, it.name, kindOf(it)) }
            .sortedBy { it.name.lowercase() }

    private fun kindOf(route: MediaRouter.RouteInfo): SpeakerDevice.Kind {
        val device = CastDevice.getFromBundle(route.extras)
        return when {
            device?.hasCapability(CastDevice.CAPABILITY_MULTIZONE_GROUP) == true -> SpeakerDevice.Kind.GROUP
            device?.hasCapability(CastDevice.CAPABILITY_VIDEO_OUT) == true -> SpeakerDevice.Kind.TV
            else -> SpeakerDevice.Kind.SPEAKER
        }
    }

    override fun connect(id: String) {
        val router = MediaRouter.getInstance(context)
        val route = castRoutes(router).firstOrNull { it.id == id }
        if (route == null) {
            log.w("the speaker that was chosen is gone")
            current.value = SoundOutput.Phone()
            return
        }
        goesOnHere = false
        // From one speaker to another, playback stays with the first until the second is there.
        if (current.value !is SoundOutput.On) current.value = SoundOutput.Connecting(route.name)
        router.selectRoute(route) // the Cast framework starts its session from this
    }

    override fun disconnect(goesOn: Boolean) {
        goesOnHere = goesOn
        cast?.sessionManager?.endCurrentSession(true)
        MediaRouter.getInstance(context).unselect(MediaRouter.UNSELECT_REASON_STOPPED)
        // While connecting there may be no session yet whose end would say so.
        if (current.value is SoundOutput.Connecting) current.value = SoundOutput.Phone()
    }

    /**
     * Another device plays there now. The phone goes, and leaves it playing: ending the
     * session as [disconnect] does would stop it.
     */
    private fun leaveTo(other: CastSpeaker) {
        if ((current.value as? SoundOutput.On)?.speaker !== other) return
        log.i("another device plays on the speaker now")
        goesOnHere = false
        cast?.sessionManager?.endCurrentSession(false)
        backHere()
    }

    private fun use(session: CastSession) {
        val client = session.remoteMediaClient ?: return
        (current.value as? SoundOutput.On)?.let { (it.speaker as CastSpeaker).close() }
        log.i("playing on a speaker")
        val speaker = CastSpeaker(session, client, context, owner)
        // Not within the speaker's own call: letting it go takes its listeners away.
        speaker.onTaken = { ContextCompat.getMainExecutor(context).execute { leaveTo(speaker) } }
        current.value = SoundOutput.On(speaker)
    }

    private fun backHere(failed: String? = null) {
        val was = current.value
        (was as? SoundOutput.On)?.let { (it.speaker as CastSpeaker).close() }
        if (was is SoundOutput.Phone && failed == null) return
        current.value = SoundOutput.Phone(goesOn = goesOnHere, failed = failed)
        goesOnHere = false
    }

    private val CastSession.name get() = castDevice?.friendlyName.orEmpty()

    private inner class Sessions : SessionManagerListener<CastSession> {
        override fun onSessionStarting(session: CastSession) {
            // Also when it was chosen in the system's own list.
            if (current.value !is SoundOutput.On) current.value = SoundOutput.Connecting(session.name)
        }

        override fun onSessionStarted(
            session: CastSession,
            id: String,
        ) = use(session)

        override fun onSessionStartFailed(
            session: CastSession,
            error: Int,
        ) {
            log.w("could not connect to the speaker: %d", error)
            backHere(failed = session.name)
        }

        override fun onSessionEnding(session: CastSession) {
            // Its place is still known now, and no longer once the session has ended.
            val speaker = (current.value as? SoundOutput.On)?.speaker as? CastSpeaker ?: return
            speaker.close()
            // However it came to an end (the system's own list can do it too): what is ours falls silent.
            if (!speaker.isTaken) session.remoteMediaClient?.stop()
        }

        override fun onSessionEnded(
            session: CastSession,
            error: Int,
        ) {
            log.i("the speaker is let go: %d", error)
            // Going over to another speaker ends the first one's session on the way.
            if (cast?.sessionManager?.currentCastSession?.let { it !== session && it.isConnected } == true) return
            backHere()
        }

        override fun onSessionResuming(
            session: CastSession,
            id: String,
        ) = Unit

        override fun onSessionResumed(
            session: CastSession,
            wasSuspended: Boolean,
        ) {
            val speaker = (current.value as? SoundOutput.On)?.speaker as? CastSpeaker
            if (speaker?.isOf(session) == true) speaker.isReachable = true else use(session)
        }

        override fun onSessionResumeFailed(
            session: CastSession,
            error: Int,
        ) = backHere()

        override fun onSessionSuspended(
            session: CastSession,
            reason: Int,
        ) {
            log.i("the speaker is out of reach for now: %d", reason)
            ((current.value as? SoundOutput.On)?.speaker as? CastSpeaker)?.isReachable = false
        }
    }

    /** The system's list of outputs can bring playback back to the phone: then it goes on here. */
    private inner class Transfers : SessionTransferCallback() {
        override fun onTransferring(transferType: Int) {
            if (transferType == TRANSFER_TYPE_FROM_REMOTE_TO_LOCAL) goesOnHere = true
        }
    }

    private object Options : OptionsProvider {
        override fun getCastOptions(context: Context): CastOptions =
            CastOptions
                .Builder()
                .setReceiverApplicationId(RECEIVER)
                // Said each time instead ([disconnect], [Sessions.onSessionEnding]): with it on, a phone
                // that leaves a speaker to another device stops what that one plays, whatever
                // `endCurrentSession` is told.
                .setStopReceiverApplicationWhenEndingSession(false)
                .setRemoteToLocalEnabled(true)
                // The playback service holds the connection; a new process starts on the phone.
                .setResumeSavedSession(false)
                .setEnableReconnectionService(false)
                // The notification and the media session are Media3's, as for the phone's player.
                .setCastMediaOptions(
                    CastMediaOptions
                        .Builder()
                        .setMediaSessionEnabled(false)
                        .setNotificationOptions(null)
                        .build(),
                ).build()

        override fun getAdditionalSessionProviders(context: Context): List<SessionProvider>? = null
    }

    private companion object {
        const val RECEIVER = CastMediaControlIntent.DEFAULT_MEDIA_RECEIVER_APPLICATION_ID
    }
}

/** One connection to a speaker, or to a group of them. */
internal class CastSpeaker(
    private val session: CastSession,
    private val client: RemoteMediaClient,
    private val context: Context,
    private val owner: String,
) : Speaker {
    override var onChange: () -> Unit = {}

    /** The episode there is another device's from now on. */
    var onTaken: () -> Unit = {}
    private val episode = EpisodeOnSpeaker(owner)
    override val name: String = session.castDevice?.friendlyName.orEmpty()

    /** The last that was heard of the episode, for when the speaker can no longer be asked. */
    private var last = SpeakerStatus(SpeakerStatus.Phase.IDLE)
    private var hasFailed = false
    private var isClosed = false

    /** False while the network is gone, which Cast waits out for a while. */
    var isReachable = true
        set(value) {
            field = value
            onChange()
        }

    private val events =
        object : RemoteMediaClient.Callback() {
            override fun onStatusUpdated() = onChange()

            /** The status after it says only that there was an error; this says which. */
            override fun onMediaError(error: MediaError) {
                log.w("the speaker reports %s, %s, code %s", error.type, error.reason, error.detailedErrorCode)
            }
        }
    private var ticks = 0

    /**
     * Comes once a second while it plays. The place in between is guessed from the clock and the
     * speed, and a speaker can be slower than it says: a Nest Mini that was asked for 1.5x went
     * at 1.2x. So it is asked now and then, or an hour's guess would be minutes ahead.
     */
    private val progress =
        RemoteMediaClient.ProgressListener { _, _ ->
            status()
            if (++ticks % ASK_EVERY == 0) client.requestStatus()
        }
    private val volumeEvents =
        object : Cast.Listener() {
            override fun onVolumeChanged() {
                readVolume()
                onChange()
            }
        }

    init {
        client.registerCallback(events)
        client.addProgressListener(progress, PROGRESS_MS)
        session.addCastListener(volumeEvents)
    }

    fun isOf(other: CastSession) = session === other

    val isTaken get() = episode.isTaken

    /** Keeps what is known now; the speaker is not asked again. */
    fun close() {
        if (isClosed) return
        status()
        isClosed = true
        client.unregisterCallback(events)
        client.removeProgressListener(progress)
        session.removeCastListener(volumeEvents)
    }

    /**
     * The one connection besides the phone itself, which is always the first of the
     * list; nothing says which one is Cast's when there are more.
     */
    override val routingId: String?
        get() =
            MediaRouter2
                .getInstance(context)
                .controllers
                .drop(1)
                .singleOrNull()
                ?.id

    override fun status(): SpeakerStatus {
        if (isClosed) return last
        // Where ours was when it was last heard of; the speaker's word is about another's now.
        if (episode.isTaken) return last.copy(phase = SpeakerStatus.Phase.IDLE)
        if (hasFailed) return last.copy(phase = SpeakerStatus.Phase.FAILED)
        val status = client.mediaStatus ?: return SpeakerStatus(SpeakerStatus.Phase.IDLE)
        if (status.playerState > MediaStatus.PLAYER_STATE_IDLE &&
            episode.hears(status.mediaInfo?.contentId, status.note)
        ) {
            onTaken()
            return last.copy(phase = SpeakerStatus.Phase.IDLE)
        }
        val phase =
            when (status.playerState) {
                MediaStatus.PLAYER_STATE_PLAYING -> {
                    SpeakerStatus.Phase.PLAYING
                }

                MediaStatus.PLAYER_STATE_PAUSED -> {
                    SpeakerStatus.Phase.PAUSED
                }

                MediaStatus.PLAYER_STATE_BUFFERING, MediaStatus.PLAYER_STATE_LOADING -> {
                    SpeakerStatus.Phase.BUFFERING
                }

                else -> {
                    when (status.idleReason) {
                        MediaStatus.IDLE_REASON_FINISHED -> SpeakerStatus.Phase.ENDED
                        MediaStatus.IDLE_REASON_ERROR -> SpeakerStatus.Phase.FAILED
                        else -> SpeakerStatus.Phase.IDLE
                    }
                }
            }
        val isIdle = status.playerState <= MediaStatus.PLAYER_STATE_IDLE
        val now =
            SpeakerStatus(
                phase = phase,
                // An idle speaker says 0, whatever it played.
                positionMs = if (isIdle) last.positionMs else client.approximateStreamPosition,
                durationMs = client.streamDuration.takeIf { it > 0 } ?: last.durationMs,
                // A paused one may say that it plays at speed 0.
                speed = status.playbackRate.toFloat().takeIf { it > 0 } ?: last.speed,
            )
        last = now
        val waits = !isReachable && phase == SpeakerStatus.Phase.PLAYING
        return if (waits) now.copy(phase = SpeakerStatus.Phase.BUFFERING) else now
    }

    /**
     * Who looks after the episode: the last device that put its name into the queue ahead of it, which is
     * how the Mac takes over (`CastSpeaker.takeOver` there), else the one that loaded it. This phone
     * loads one episode at a time, so nothing else is ever ahead of it.
     */
    private val MediaStatus.note: String?
        get() {
            val ahead = queueItems.getOrNull(queueItems.indexOfFirst { it.itemId == currentItemId } - 1)
            return listOfNotNull(ahead?.media?.customData, mediaInfo?.customData)
                .firstNotNullOfOrNull { about -> about.optString(EpisodeOnSpeaker.NOTE).ifEmpty { null } }
        }

    override fun load(
        media: SpeakerMedia,
        startMs: Long,
        play: Boolean,
        speed: Float,
    ): ListenableFuture<*> {
        hasFailed = false
        episode.loading(media.mediaId)
        last = SpeakerStatus(SpeakerStatus.Phase.BUFFERING, startMs, speed = speed)
        // The speaker shows these, when it has a screen.
        val about = MediaMetadata(MediaMetadata.MEDIA_TYPE_MUSIC_TRACK)
        media.title?.let { about.putString(MediaMetadata.KEY_TITLE, it) }
        media.show?.let { about.putString(MediaMetadata.KEY_ARTIST, it) }
        media.artworkUrl?.let { about.addImage(WebImage(it.toUri())) }
        val info =
            MediaInfo
                .Builder(media.mediaId)
                .setContentUrl(media.url)
                .setContentType(media.type)
                .setStreamType(MediaInfo.STREAM_TYPE_BUFFERED)
                .setMetadata(about)
                .setCustomData(JSONObject().put(EpisodeOnSpeaker.NOTE, owner))
                .build()
        val request =
            MediaLoadRequestData
                .Builder()
                .setMediaInfo(info)
                .setAutoplay(play)
                .setCurrentTime(startMs)
                .setPlaybackRate(speed.toDouble())
                .build()
        return ask("load", onFailure = { hasFailed = true }, onAnswer = episode::loaded) { load(request) }
    }

    override fun play() = ask("play") { play() }

    override fun pause() = ask("pause") { pause() }

    override fun seekTo(positionMs: Long) =
        ask("seek") { seek(MediaSeekOptions.Builder().setPosition(positionMs).build()) }

    override fun setSpeed(speed: Float) = ask("speed") { setPlaybackRate(speed.toDouble()) }

    private fun ask(
        what: String,
        onFailure: () -> Unit = {},
        onAnswer: () -> Unit = {},
        command: RemoteMediaClient.() -> PendingResult<RemoteMediaClient.MediaChannelResult>,
    ): ListenableFuture<*> {
        if (isClosed) return Futures.immediateVoidFuture()
        val answered = SettableFuture.create<Unit>()
        client.command().setResultCallback({ result ->
            val status = result.status
            // Replaced: another command of the same kind followed at once.
            if (!status.isSuccess && status.statusCode != RemoteMediaClient.STATUS_REPLACED) {
                log.w("%s failed on the speaker: %d", what, status.statusCode)
                onFailure()
            }
            // A load that another one took the place of leaves that one on its way.
            if (status.statusCode != RemoteMediaClient.STATUS_REPLACED) onAnswer()
            answered.set(Unit)
            onChange()
        }, ANSWER_SEC, TimeUnit.SECONDS)
        return answered
    }

    private var steps = 0
    private var silent = false

    init {
        readVolume()
    }

    private fun readVolume() {
        try {
            steps = (session.volume * Speaker.VOLUME_STEPS).roundToInt()
            silent = session.isMute
        } catch (gone: IllegalStateException) {
            log.w(gone, "the speaker's volume is not known")
        }
    }

    override var volume: Int
        get() = steps
        set(value) {
            steps = value
            change { session.volume = value.toDouble() / Speaker.VOLUME_STEPS }
        }

    override var isMuted: Boolean
        get() = silent
        set(value) {
            silent = value
            change { session.isMute = value }
        }

    private fun change(command: () -> Unit) {
        if (isClosed) return
        try {
            command()
        } catch (gone: IOException) {
            log.w(gone, "the speaker's volume did not change")
        } catch (gone: IllegalStateException) {
            log.w(gone, "the speaker's volume did not change")
        }
    }

    private companion object {
        const val PROGRESS_MS = 1_000L
        const val ASK_EVERY = 5
        const val ANSWER_SEC = 15L
    }
}
