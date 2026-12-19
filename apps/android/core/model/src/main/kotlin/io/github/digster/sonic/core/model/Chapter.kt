package io.github.digster.sonic.core.model

/**
 * A chapter of an episode, from the publisher: a podcast:chapters JSON file
 * named in the feed, or ID3 CHAP frames inside an MP3. It runs from [startMs]
 * to the next chapter's start (the last one to the end of the episode).
 */
data class Chapter(
    val startMs: Long,
    val title: String?,
    /** A link the publisher attached to the chapter. */
    val url: String? = null,
    val imageUrl: String? = null,
)

/** Finding one's way through a list of chapters, sorted by start. */
object Chapters {
    /**
     * Within this much of a chapter's start, "previous chapter" goes to the one
     * before; further in, it goes back to the start of this one, as music
     * players do with tracks.
     */
    const val RESTART_WINDOW_MS = 3_000L

    /** The index of the chapter playing at [positionMs]; null before the first starts, or with none. */
    fun indexAt(
        chapters: List<Chapter>,
        positionMs: Long,
    ): Int? = chapters.indexOfLast { it.startMs <= positionMs }.takeIf { it >= 0 }

    /** Where chapter [index] ends: the next one's start, else the episode's end ([durationMs]), if known. */
    fun endOf(
        chapters: List<Chapter>,
        index: Int,
        durationMs: Long?,
    ): Long? = chapters.getOrNull(index + 1)?.startMs ?: durationMs

    /** Where "next chapter" goes from [positionMs]; null in the last chapter. */
    fun nextStart(
        chapters: List<Chapter>,
        positionMs: Long,
    ): Long? = chapters.firstOrNull { it.startMs > positionMs }?.startMs

    /** Where "previous chapter" goes from [positionMs]: this chapter's start, or the one before (see [RESTART_WINDOW_MS]). */
    fun previousStart(
        chapters: List<Chapter>,
        positionMs: Long,
    ): Long {
        val index = indexAt(chapters, positionMs) ?: return 0
        val start = chapters[index].startMs
        if (positionMs - start > RESTART_WINDOW_MS || index == 0) return start
        return chapters[index - 1].startMs
    }

    /**
     * A publisher's list made usable: sorted by start, one chapter per start
     * time (the first listed wins), none before zero. Episodes often start their
     * first chapter a little after zero; that is kept as it is.
     */
    fun tidy(chapters: List<Chapter>): List<Chapter> =
        chapters
            .filter { it.startMs >= 0 }
            .sortedBy { it.startMs }
            .distinctBy { it.startMs }
}
