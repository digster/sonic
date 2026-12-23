package io.github.digster.sonic.core.playback

import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.flowOf

/** An episode, as a speaker is given it: it fetches the audio from the publisher itself. */
data class SpeakerMedia(
    val mediaId: String,
    val url: String,
    val type: String,
    val title: String?,
    val show: String?,
    val artworkUrl: String?,
)

/** What a speaker says it is doing. */
data class SpeakerStatus(
    val phase: Phase,
    val positionMs: Long = 0,
    val durationMs: Long? = null,
    val speed: Float = 1f,
) {
    enum class Phase {
        /** Nothing of Sonic's is loaded: not yet, or it was stopped from elsewhere ("Hey Google, stop"). */
        IDLE,
        BUFFERING,
        PLAYING,
        PAUSED,

        /** The episode played to its end. */
        ENDED,

        /** The speaker cannot play the episode, or cannot reach it. */
        FAILED,
    }
}

/**
 * A speaker that playback goes to, over the network. Google Cast's is
 * `CastSpeaker`; the tests have one of their own. Everything is called, and
 * calls back, on the main thread. A command's future is done once the speaker
 * has answered, or did not in time; what came of it is in [status].
 */
interface Speaker {
    val name: String

    /** Android's id for the connection, by which the system's controls name the speaker; null when unknown. */
    val routingId: String? get() = null

    /** Called when [status], [volume] or [isMuted] may have changed. */
    var onChange: () -> Unit

    /**
     * As things stand now, the position included. An episode that stopped or failed, and
     * one whose connection is gone, is where it was last known to be.
     */
    fun status(): SpeakerStatus

    fun load(
        media: SpeakerMedia,
        startMs: Long,
        play: Boolean,
        speed: Float,
    ): ListenableFuture<*>

    fun play(): ListenableFuture<*>

    fun pause(): ListenableFuture<*>

    fun seekTo(positionMs: Long): ListenableFuture<*>

    fun setSpeed(speed: Float): ListenableFuture<*>

    /** From 0 to [VOLUME_STEPS]. */
    var volume: Int
    var isMuted: Boolean

    companion object {
        const val VOLUME_STEPS = 20

        /** The speeds a Cast speaker plays at; Sonic's own player goes to 3. */
        val SPEEDS = 0.5f..2f
    }
}

/** A speaker, or a TV, that can be chosen. */
data class SpeakerDevice(
    val id: String,
    val name: String,
    val kind: Kind,
) {
    enum class Kind { SPEAKER, GROUP, TV }
}

/** Where the sound comes out. */
sealed interface SoundOutput {
    /** This phone, with whatever is connected to it. */
    data class Phone(
        /**
         * Whether an episode that played on a speaker plays on here: when the
         * listener chose the phone. When the speaker was lost it waits instead,
         * so a phone in a pocket or on a night stand does not start to talk.
         */
        val goesOn: Boolean = false,
        /** The speaker that could not be reached just now. */
        val failed: String? = null,
    ) : SoundOutput

    data class Connecting(
        val name: String,
    ) : SoundOutput

    data class On(
        val speaker: Speaker,
    ) : SoundOutput
}

/** The speakers in reach, and which one playback goes to. */
interface Speakers {
    /** False where casting cannot work: a phone without Google Play services. */
    val isAvailable: StateFlow<Boolean>
    val output: StateFlow<SoundOutput>

    /** What is in reach. Looks for speakers while it is collected, which costs battery: only while they are shown. */
    val found: Flow<List<SpeakerDevice>>

    /** Gets ready to connect, also from the system's own list; safe to call again. */
    fun start()

    /** Plays on the device with this id from now on. */
    fun connect(id: String)

    /** Back to the phone; an episode that is playing plays on here if it [goesOn]. */
    fun disconnect(goesOn: Boolean)

    /** Only the phone. */
    object None : Speakers {
        override val isAvailable = MutableStateFlow(false).asStateFlow()
        override val output = MutableStateFlow<SoundOutput>(SoundOutput.Phone()).asStateFlow()
        override val found = flowOf(emptyList<SpeakerDevice>())

        override fun start() = Unit

        override fun connect(id: String) = Unit

        override fun disconnect(goesOn: Boolean) = Unit
    }
}
