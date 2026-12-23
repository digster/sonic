package io.github.digster.sonic.core.playback

import android.content.Context
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import timber.log.Timber
import java.io.File

/** Lets a clip be heard before it is shared, beside the player and without its history. */
interface ClipPreview {
    val isPlaying: StateFlow<Boolean>

    fun play(file: File)

    fun stop()
}

/** On the main thread. It takes the audio focus, so an episode playing on this phone pauses. */
@OptIn(UnstableApi::class)
class ExoClipPreview(
    private val context: Context,
) : ClipPreview {
    private val playing = MutableStateFlow(false)
    override val isPlaying: StateFlow<Boolean> = playing.asStateFlow()
    private var player: ExoPlayer? = null

    override fun play(file: File) {
        stop()
        val speech =
            AudioAttributes
                .Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_SPEECH)
                .build()
        player =
            ExoPlayer
                .Builder(context)
                // handleAudioFocus =
                .setAudioAttributes(speech, true)
                .setHandleAudioBecomingNoisy(true)
                .build()
                .apply {
                    addListener(
                        object : Player.Listener {
                            override fun onPlaybackStateChanged(state: Int) {
                                if (state == Player.STATE_ENDED) stop()
                            }

                            override fun onPlayWhenReadyChanged(
                                playWhenReady: Boolean,
                                reason: Int,
                            ) {
                                // A call, or headphones that came out.
                                if (!playWhenReady) stop()
                            }

                            override fun onPlayerError(error: PlaybackException) {
                                Timber.tag("sonic.player").w(error, "the clip could not be played")
                                stop()
                            }
                        },
                    )
                    setMediaItem(MediaItem.fromUri(android.net.Uri.fromFile(file)))
                    prepare()
                    play()
                }
        playing.value = true
    }

    override fun stop() {
        val old = player ?: return
        player = null // first: letting it go calls back
        old.release()
        playing.value = false
    }
}
