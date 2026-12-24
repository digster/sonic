package io.github.digster.sonic.core.playback

import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.SettableFuture
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow

/** A speaker that notes what it is asked, and says what the test wants. It loads when [answer] is called. */
class FakeSpeaker(
    override val name: String = "Kitchen",
) : Speaker {
    override var onChange: () -> Unit = {}
    val asked = mutableListOf<String>()
    var media: SpeakerMedia? = null
        private set
    val unanswered = mutableListOf<SettableFuture<Unit>>()

    var phase = SpeakerStatus.Phase.IDLE
    var positionMs = 0L
    var speed = 1f

    /** How long it finds the audio to be; null until it knows. */
    var durationMs: Long? = null
    private var plays = false

    override fun status() = SpeakerStatus(phase, positionMs, durationMs = durationMs, speed = speed)

    override fun load(
        media: SpeakerMedia,
        startMs: Long,
        play: Boolean,
        speed: Float,
    ): ListenableFuture<*> {
        this.media = media
        asked += "load ${media.mediaId} at $startMs ${if (play) "playing" else "paused"} $speed"
        positionMs = startMs
        plays = play
        this.speed = speed
        return SettableFuture.create<Unit>().also { unanswered += it }
    }

    /** The last load is done: the episode plays or is paused, as asked, unless [with] says otherwise. */
    fun answer(with: SpeakerStatus.Phase? = null) {
        phase = with ?: if (plays) SpeakerStatus.Phase.PLAYING else SpeakerStatus.Phase.PAUSED
        val waiting = unanswered.toList()
        unanswered.clear()
        waiting.forEach { it.set(Unit) }
    }

    /** Something happened on the speaker. */
    fun say(
        phase: SpeakerStatus.Phase,
        positionMs: Long = this.positionMs,
    ) {
        this.phase = phase
        this.positionMs = positionMs
        onChange()
    }

    private fun done(
        what: String,
        change: () -> Unit,
    ): ListenableFuture<*> {
        asked += what
        change()
        onChange()
        return Futures.immediateVoidFuture()
    }

    override fun play() = done("play") { phase = SpeakerStatus.Phase.PLAYING }

    override fun pause() = done("pause") { phase = SpeakerStatus.Phase.PAUSED }

    override fun seekTo(positionMs: Long) = done("seek $positionMs") { this.positionMs = positionMs }

    override fun setSpeed(speed: Float) = done("speed $speed") { this.speed = speed }

    override var volume = 10
    override var isMuted = false
}

/** Speakers that are where the test puts them. */
class FakeSpeakers : Speakers {
    override val isAvailable = MutableStateFlow(true)
    override val output = MutableStateFlow<SoundOutput>(SoundOutput.Phone())
    val devices = MutableStateFlow(emptyList<SpeakerDevice>())
    override val found: Flow<List<SpeakerDevice>> = devices
    val asked = mutableListOf<String>()

    override fun start() = Unit

    override fun connect(id: String) {
        asked += "connect $id"
    }

    override fun disconnect(goesOn: Boolean) {
        asked += "disconnect $goesOn"
        output.value = SoundOutput.Phone(goesOn)
    }
}
