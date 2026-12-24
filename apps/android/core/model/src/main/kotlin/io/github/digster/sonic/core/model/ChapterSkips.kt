package io.github.digster.sonic.core.model

/**
 * The parts of an episode that are skipped: those its show's rules mean, by its chapters'
 * titles, and its ads, when they are to be ([adding]). The rules and their cases are
 * shared with the Mac (fixtures/chapter-skips, fixtures/digests).
 */
data class ChapterSkips(
    /** Apart from each other, in order. */
    val ranges: List<Range>,
) {
    data class Range(
        val startMs: Long,
        /** Null when it goes on to the episode's end. */
        val endMs: Long?,
    ) {
        operator fun contains(positionMs: Long): Boolean =
            positionMs >= startMs && (endMs == null || positionMs < endMs)
    }

    /** These with the [ads] of an episode of this length. */
    fun adding(
        ads: List<EpisodeDigest.Ad>,
        durationMs: Long,
    ): ChapterSkips {
        val theirs =
            ads.filter { it.endMs > it.startMs }.map { ad ->
                Range(ad.startMs, ad.endMs.takeIf { it < durationMs - 3_000 })
            }
        if (theirs.isEmpty()) return this
        val joined = mutableListOf<Range>()
        for (range in (ranges + theirs).sortedBy { it.startMs }) {
            val last = joined.lastOrNull()
            // Everything after one that goes on to the end is in it.
            if (last != null && last.endMs == null) break
            if (last?.endMs != null && range.startMs <= last.endMs + 1_000) {
                joined[joined.lastIndex] = Range(last.startMs, range.endMs?.let { maxOf(it, last.endMs) })
            } else {
                joined += range
            }
        }
        val first = joined.first()
        return if (first.startMs < 1_000 && first.endMs == null) NONE else ChapterSkips(joined)
    }

    /** The range [positionMs] is in. */
    fun at(positionMs: Long): Range? = ranges.find { positionMs in it }

    /** Where an episode left at [leftAtMs] goes on by itself. */
    fun start(leftAtMs: Long): Long = at(leftAtMs)?.endMs ?: leftAtMs

    companion object {
        val NONE = ChapterSkips(emptyList())

        /** What [rules] skip of an episode with these [chapters], sorted by their starts. */
        fun of(
            rules: List<String>,
            chapters: List<Chapter>,
        ): ChapterSkips {
            val wanted = rules.map(::words).filter { it.isNotEmpty() }
            val meant = chapters.map { chapter -> wanted.any { isIn(it, words(chapter.title.orEmpty())) } }
            // Nothing would be left of the episode.
            if (meant.all { it } && (chapters.firstOrNull()?.startMs ?: 0) < 1_000) return NONE
            val ranges = mutableListOf<Range>()
            chapters.forEachIndexed { index, chapter ->
                if (!meant[index] || (index > 0 && meant[index - 1])) return@forEachIndexed
                val next = (index + 1..chapters.lastIndex).firstOrNull { !meant[it] }
                ranges += Range(chapter.startMs, next?.let { chapters[it].startMs })
            }
            return ChapterSkips(ranges)
        }

        /** Whether [rule] means a chapter called [title]: its words, whole and one after the other. */
        fun matches(
            rule: String,
            title: String?,
        ): Boolean = isIn(words(rule), words(title.orEmpty()))

        private fun isIn(
            rule: List<String>,
            title: List<String>,
        ): Boolean = rule.isNotEmpty() && title.windowed(rule.size).any { it == rule }

        private fun words(text: String): List<String> {
            val out = StringBuilder()
            SearchTerms.fold(text).codePoints().forEach { code ->
                if (Character.getType(code) in LETTERS_AND_NUMBERS) out.appendCodePoint(code) else out.append(' ')
            }
            return out.split(' ').filter { it.isNotEmpty() }
        }

        /** Unicode's categories L and N. */
        private val LETTERS_AND_NUMBERS =
            setOf(
                Character.UPPERCASE_LETTER,
                Character.LOWERCASE_LETTER,
                Character.TITLECASE_LETTER,
                Character.MODIFIER_LETTER,
                Character.OTHER_LETTER,
                Character.DECIMAL_DIGIT_NUMBER,
                Character.LETTER_NUMBER,
                Character.OTHER_NUMBER,
            ).map { it.toInt() }.toSet()
    }
}
