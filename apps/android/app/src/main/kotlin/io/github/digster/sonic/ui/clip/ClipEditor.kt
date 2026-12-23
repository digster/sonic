package io.github.digster.sonic.ui.clip

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.listSaver
import androidx.compose.runtime.setValue
import io.github.digster.sonic.core.model.Clip
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.playback.ClipPreview
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import java.io.File
import java.io.IOException

/** A clip that is being made: of which episode, and the moment it was asked for at. */
data class ClipDraft(
    val ref: EpisodeRef,
    val title: String?,
    val momentSec: Long,
    val durationSec: Long?,
) {
    /** The part of the episode to choose from: a clip of any length fits on either side of the moment. */
    val reach: LongRange
        get() {
            val end = minOf(momentSec + REACH, durationSec ?: Long.MAX_VALUE)
            return maxOf(0, momentSec - REACH)..maxOf(end, Clip.proposed(momentSec, durationSec).endSec)
        }

    companion object {
        private const val REACH = 150L

        /** Keeps the sheet open, and what it is for, when the phone is turned. */
        val Saver: Saver<ClipDraft?, Any> =
            listSaver(
                save = { draft ->
                    draft?.run { listOf(ref.podcastId, ref.guid, title, momentSec, durationSec) }.orEmpty()
                },
                restore = {
                    if (it.isEmpty()) {
                        null
                    } else {
                        val ref = EpisodeRef(it[0] as String, it[1] as String)
                        ClipDraft(ref, it[2] as String?, it[3] as Long, it[4] as Long?)
                    }
                },
            )
    }
}

/**
 * What the clip sheet does: moves the clip's ends, cuts it, and lets it be heard.
 * It is cut when it is first needed, and what is heard is the very file that is
 * shared; moving an end makes it another clip.
 */
class ClipEditor(
    private val draft: ClipDraft,
    initial: Clip,
    private val make: suspend (Clip) -> File,
    private val preview: ClipPreview,
    private val scope: CoroutineScope,
) {
    var clip by mutableStateOf(initial)
        private set
    var isMaking by mutableStateOf(false)
        private set
    var hasFailed by mutableStateOf(false)
        private set

    private var made: Pair<Clip, File>? = null
    private var making: Job? = null

    fun startAt(sec: Long) = change(clip.startingAt(sec.coerceIn(draft.reach), draft.durationSec))

    fun endAt(sec: Long) = change(clip.endingAt(sec.coerceIn(draft.reach), draft.durationSec))

    private fun change(to: Clip) {
        if (to == clip) return
        stop()
        clip = to
    }

    /** Plays the clip, or stops it. */
    fun listen() {
        if (preview.isPlaying.value) preview.stop() else withFile(preview::play)
    }

    fun share(onReady: (File) -> Unit) =
        withFile {
            preview.stop()
            onReady(it)
        }

    /** Nothing goes on after this: the sheet closes, or the clip is another one now. */
    fun stop() {
        preview.stop()
        making?.cancel()
        isMaking = false
        hasFailed = false
    }

    private fun withFile(use: (File) -> Unit) {
        val wanted = clip
        made?.takeIf { (of, file) -> of == wanted && file.exists() }?.let { (_, file) -> return use(file) }
        making?.cancel()
        isMaking = true
        hasFailed = false
        making =
            scope.launch {
                try {
                    val file = make(wanted)
                    made = wanted to file
                    isMaking = false
                    use(file)
                } catch (_: IOException) {
                    // The clip maker's log says why.
                    isMaking = false
                    hasFailed = true
                }
            }
    }
}
