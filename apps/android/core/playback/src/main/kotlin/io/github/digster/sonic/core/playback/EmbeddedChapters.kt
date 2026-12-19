package io.github.digster.sonic.core.playback

import androidx.annotation.OptIn
import androidx.media3.common.Metadata
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import io.github.digster.sonic.core.model.Chapter
import io.github.digster.sonic.core.model.Chapters
import androidx.media3.extractor.metadata.Chapter as MediaChapter

/**
 * Chapters inside the audio file, as the player's extractors report them in
 * the tracks' metadata: ID3 CHAP frames in an MP3, QuickTime chapters in an
 * M4A. Hidden chapters (artwork changes) are left out. (Media3 marks its
 * metadata classes "unstable": they may change between versions.)
 */
@OptIn(UnstableApi::class)
internal object EmbeddedChapters {
    fun from(tracks: Tracks): List<Chapter> =
        from(
            tracks.groups
                .flatMap { group -> (0 until group.length).mapNotNull { group.getTrackFormat(it).metadata } }
                .flatMap { metadata -> (0 until metadata.length()).map(metadata::get) },
        )

    fun from(entries: List<Metadata.Entry>): List<Chapter> =
        Chapters.tidy(
            entries
                .filterIsInstance<MediaChapter>()
                .filterNot { it.isHidden }
                .map {
                    Chapter(
                        it.startTimeMs,
                        it.title
                            ?.value
                            ?.trim()
                            ?.takeIf(String::isNotEmpty),
                    )
                },
        )
}
