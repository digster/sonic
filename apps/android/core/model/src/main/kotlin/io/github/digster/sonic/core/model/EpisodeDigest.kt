package io.github.digster.sonic.core.model

import kotlin.math.abs

/**
 * What Sonic on the Mac made of an episode by listening to it: a summary, chapters, and
 * where the ads are. It comes through Drive. How both apps use one is in fixtures/digests.
 */
data class EpisodeDigest(
    /** The length of the audio it was made from. */
    val audioMs: Long,
    val summary: String? = null,
    /** Things said in it that are worth knowing. */
    val points: List<String> = emptyList(),
    val chapters: List<Chapter> = emptyList(),
    val ads: List<Ad> = emptyList(),
    /** Whether a transcript was made too: the publisher gives none. */
    val hasTranscript: Boolean = false,
) {
    data class Ad(
        val startMs: Long,
        /** Where the episode goes on. */
        val endMs: Long,
    )

    /**
     * Whether its times are places in audio of this length. Ads that are put in at
     * download differ from copy to copy, and move everything after them.
     */
    fun fits(durationMs: Long?): Boolean = durationMs != null && abs(durationMs - audioMs) <= TOLERANCE_MS

    /** The ad at [positionMs]. */
    fun adAt(positionMs: Long): Ad? = ads.firstOrNull { positionMs >= it.startMs && positionMs < it.endMs }

    private companion object {
        /** How far two lengths of the same audio may be apart. */
        const val TOLERANCE_MS = 2_000L
    }
}
