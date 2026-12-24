package io.github.digster.sonic.core.playback

import io.github.digster.sonic.core.model.Chapter
import io.github.digster.sonic.core.model.EpisodeDigest
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/** An ad that Sonic skipped by itself. */
data class SkippedAd(
    /** Where the episode was when it was skipped. */
    val fromMs: Long,
    /** Where it went on. */
    val toMs: Long,
) {
    /** The way back is of use to somebody who heard it go: for ten seconds of the episode. */
    fun isRecentAt(positionMs: Long): Boolean = positionMs in toMs..toMs + 10_000
}

/**
 * What holds of the digest of the episode in the player. The playback service says so,
 * since only it knows how long the audio really is (fixtures/digests); the screens show it.
 * Sonic runs in one process, so a process-wide state is enough, as for [SleepTimer].
 */
object DigestInPlay {
    data class State(
        val episode: EpisodeRef? = null,
        /** Its ads; empty when none are known, or the audio is another than the one listened to. */
        val ads: List<EpisodeDigest.Ad> = emptyList(),
        /** Chapters for an episode whose publisher gives none. */
        val chapters: List<Chapter> = emptyList(),
        val skipped: SkippedAd? = null,
    ) {
        fun adAt(positionMs: Long): EpisodeDigest.Ad? = ads.find { positionMs >= it.startMs && positionMs < it.endMs }
    }

    private val current = MutableStateFlow(State())
    val state: StateFlow<State> = current.asStateFlow()

    /** [digest] is null when there is none, or its times do not hold. */
    internal fun use(
        episode: EpisodeRef?,
        digest: EpisodeDigest?,
    ) = current.update { now ->
        State(
            episode,
            digest?.ads.orEmpty(),
            digest?.chapters.orEmpty(),
            now.skipped.takeIf { now.episode == episode && digest != null },
        )
    }

    internal fun skipped(ad: SkippedAd) = current.update { it.copy(skipped = ad) }
}
