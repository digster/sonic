package io.github.digster.sonic.core.playback

import io.github.digster.sonic.core.data.DigestRepository
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.QueueRepository
import io.github.digster.sonic.core.data.chapters.ChaptersRepository
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flowOf

/**
 * What the playback service needs from the app. The application object provides
 * it, so this module does not depend on the app module.
 */
class PlaybackEnvironment(
    val listening: ListeningRepository,
    val queue: QueueRepository,
    val chapters: ChaptersRepository,
    /** What the Mac made of episodes: their ads, and chapters where the publisher gives none. */
    val digests: DigestRepository,
    /** The skip lengths in Settings, as they change. */
    val skipLengths: Flow<SkipLengths> = flowOf(SkipLengths()),
    /** Fires after each Drive sync, which may have brought another place for the episode in the player. */
    val synced: Flow<Unit> = emptyFlow(),
    /** The speed chosen last, as it changes: for shows that have none of their own. */
    val speed: Flow<Double> = flowOf(1.0),
    /** Whether pauses are shortened and speech is evened out, as that changes. */
    val sound: Flow<SoundSettings> = flowOf(SoundSettings()),
    /** Whether the ads that a digest knows are skipped. */
    val skipsAds: Flow<Boolean> = flowOf(false),
    /** The speakers that playback can go to. */
    val speakers: Speakers = Speakers.None,
) {
    /** Implemented by the Application. */
    interface Provider {
        val playbackEnvironment: PlaybackEnvironment
    }
}
