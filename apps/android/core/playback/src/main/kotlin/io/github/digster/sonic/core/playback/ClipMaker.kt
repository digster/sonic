package io.github.digster.sonic.core.playback

import android.content.Context
import androidx.annotation.OptIn
import androidx.core.net.toUri
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.Clock
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSourceBitmapLoader
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultAssetLoaderFactory
import androidx.media3.transformer.DefaultDecoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import io.github.digster.sonic.core.model.Clip
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import timber.log.Timber
import java.io.File
import java.io.IOException
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** Cuts a stretch out of an episode, into a file other apps can play. */
interface ClipMaker {
    /**
     * [clip] of the audio at [url] (a file or a stream), called what the rules say
     * for [title]. Throws an [IOException] when it cannot be made. The file is kept
     * for a day: the app it is shared with may take its time to read it.
     */
    suspend fun make(
        url: String,
        clip: Clip,
        title: String?,
    ): File
}

/**
 * The real one. The clip is AAC in an M4A file, whatever the episode is: every
 * app plays that, and it is the sound as published, at its own speed and without
 * voice boost. Of a stream only the stretch is fetched.
 */
@OptIn(UnstableApi::class)
class TransformerClipMaker(
    private val context: Context,
    private val folder: File = File(context.cacheDir, FOLDER),
) : ClipMaker {
    private val log get() = Timber.tag("sonic.player")

    override suspend fun make(
        url: String,
        clip: Clip,
        title: String?,
    ): File {
        val file =
            withContext(Dispatchers.IO) {
                removeOld()
                // A folder for each, so the name is the clip's own, and a clip that is still being read is not replaced.
                File(folder, System.nanoTime().toString()).apply { mkdirs() }.resolve(clip.fileName(title))
            }
        val start = System.nanoTime()
        withContext(Dispatchers.Main) { export(url, clip, file) }
        log.i("a clip of %d s made in %d ms", clip.lengthSec, (System.nanoTime() - start) / 1_000_000)
        return file
    }

    private suspend fun export(
        url: String,
        clip: Clip,
        file: File,
    ) = suspendCancellableCoroutine { waiting ->
        val listener =
            object : Transformer.Listener {
                override fun onCompleted(
                    composition: Composition,
                    result: ExportResult,
                ) = waiting.resume(Unit)

                override fun onError(
                    composition: Composition,
                    result: ExportResult,
                    exception: ExportException,
                ) {
                    log.w(exception, "the clip could not be made: %s", exception.errorCodeName)
                    waiting.resumeWithException(IOException(exception))
                }
            }
        val transformer =
            Transformer
                .Builder(context)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .setAssetLoaderFactory(
                    DefaultAssetLoaderFactory(
                        context,
                        DefaultDecoderFactory.Builder(context).build(),
                        Clock.DEFAULT,
                        DefaultMediaSourceFactory(episodeAudio(context)),
                        DataSourceBitmapLoader.Builder(context).build(),
                    ),
                ).addListener(listener)
                .build()
        val stretch =
            MediaItem.ClippingConfiguration
                .Builder()
                .setStartPositionMs(clip.startSec * 1000)
                .setEndPositionMs(clip.endSec * 1000)
                .build()
        val item =
            MediaItem
                .Builder()
                .setUri(url.toUri())
                .setClippingConfiguration(stretch)
                .build()
        // Artwork inside the audio file counts as a video track of one picture.
        transformer.start(EditedMediaItem.Builder(item).setRemoveVideo(true).build(), file.path)
        waiting.invokeOnCancellation {
            // Cancelled from anywhere, but the transformer is the main thread's.
            context.mainExecutor.execute {
                transformer.cancel()
                file.parentFile?.deleteRecursively()
            }
        }
    }

    private fun removeOld() {
        val dayAgo = System.currentTimeMillis() - 24 * 3600 * 1000L
        folder.listFiles()?.filter { it.lastModified() < dayAgo }?.forEach { it.deleteRecursively() }
    }

    companion object {
        /** In the cache folder; the manifest's file provider hands out what is in it. */
        const val FOLDER = "clips"
    }
}
