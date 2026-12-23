package io.github.digster.sonic.core.model

/**
 * A stretch of an episode to share as a file of its own. The rules and their cases
 * are shared with the Mac (fixtures/clips).
 */
data class Clip(
    val startSec: Long,
    val endSec: Long,
) {
    val lengthSec: Long get() = endSec - startSec

    /** With its start at [sec]; the end comes along when the clip would get too short or too long. */
    fun startingAt(
        sec: Long,
        durationSec: Long?,
    ): Clip {
        if (durationSec != null && durationSec < SHORTEST) return this
        val start = sec.coerceIn(0, (durationSec ?: UNBOUNDED) - SHORTEST)
        return Clip(start, endSec.coerceIn(start + SHORTEST, start + LONGEST))
    }

    /** With its end at [sec]; the start comes along when the clip would get too short or too long. */
    fun endingAt(
        sec: Long,
        durationSec: Long?,
    ): Clip {
        if (durationSec != null && durationSec < SHORTEST) return this
        val end = sec.coerceIn(SHORTEST, durationSec ?: UNBOUNDED)
        return Clip(startSec.coerceIn(maxOf(0, end - LONGEST), end - SHORTEST), end)
    }

    /** What its file is called: the episode's title and where the clip starts. */
    fun fileName(title: String?): String {
        val plain =
            title
                .orEmpty()
                .map { if (it in FORBIDDEN || it < ' ' || it == '\u007F') ' ' else it }
                .joinToString("")
                .collapseWhiteSpace()
                .trimStart { it == '.' || Text.isWhiteSpace(it) }
        val short =
            plain.substring(
                0,
                plain.offsetByCodePoints(0, minOf(NAME_LENGTH, plain.codePointCount(0, plain.length))),
            )
        val moment = BookmarkedEpisodes.moment(startSec).replace(':', '.')
        return "${short.trimWhiteSpace().ifEmpty { "Clip" }} ($moment).m4a"
    }

    companion object {
        const val SHORTEST = 3L
        const val LONGEST = 120L

        /** What is proposed: as much as people remember of what they just heard. */
        const val PROPOSED = 30L
        private const val NAME_LENGTH = 80
        private const val FORBIDDEN = "/\\:*?\"<>|"

        /** Longer than any episode, and far from overflowing. */
        private const val UNBOUNDED = Long.MAX_VALUE / 2

        /** The half minute before [momentSec]. */
        fun proposed(
            momentSec: Long,
            durationSec: Long?,
        ): Clip {
            val length = durationSec ?: UNBOUNDED
            val end = momentSec.coerceIn(minOf(PROPOSED, length), length)
            return Clip(maxOf(0, end - PROPOSED), end)
        }
    }
}
