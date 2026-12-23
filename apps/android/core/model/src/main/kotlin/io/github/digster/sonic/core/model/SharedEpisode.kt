package io.github.digster.sonic.core.model

/**
 * What another app is handed when an episode is shared. The rules and their
 * cases are shared with the Mac (fixtures/sharing); they say why its audio's
 * address is not part of it.
 */
data class SharedEpisode(
    /** "Title · Show · 12:34"; null when neither name is known. */
    val text: String?,
    /** The episode's page, else the show's. */
    val link: String?,
) {
    /** Both, for apps that take only text. */
    val message: String get() = listOfNotNull(text, link).joinToString("\n")

    companion object {
        /** The episode, at [positionSec] when given; null when nothing is known that could be shared. */
        fun of(
            title: String?,
            show: String?,
            page: String?,
            showPage: String?,
            positionSec: Long? = null,
        ): SharedEpisode? {
            val moment = positionSec?.takeIf { it > 0 }
            val names = listOfNotNull(title, show).map { it.trimWhiteSpace() }.filter { it.isNotEmpty() }
            val link = page?.takeIf(::isWeb)?.let { if (moment == null || '#' in it) it else "$it#t=$moment" }
            val shared =
                SharedEpisode(
                    text =
                        names.takeIf { it.isNotEmpty() }?.let { known ->
                            (known + listOfNotNull(moment?.let(BookmarkedEpisodes::moment))).joinToString(" · ")
                        },
                    link = link ?: showPage?.takeIf(::isWeb),
                )
            return shared.takeUnless { it.text == null && it.link == null }
        }

        private fun isWeb(address: String) =
            address.startsWithAsciiIgnoringCase("https://") || address.startsWithAsciiIgnoringCase("http://")
    }
}
