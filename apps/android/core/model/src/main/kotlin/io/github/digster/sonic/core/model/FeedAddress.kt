package io.github.digster.sonic.core.model

/**
 * Typed or pasted feed addresses, read the same way on every platform
 * (`FeedAddress` on the Mac, `discovery.normalise_feed_address` in tools/).
 * Following a show and reading what was pasted into search both use it.
 */
object FeedAddress {
    /** Podcast-app schemes that stand for a web feed: `feed://host/rss` means `https://host/rss`. */
    private val APP_SCHEMES = listOf("feed://", "itpc://", "pcast://", "podcast://")

    /**
     * [input] as a feed URL, or null when it is not a web address: trimmed,
     * podcast-app schemes read as https, `feed:https://…` loses its prefix, and
     * https added when no scheme is given. Only http and https remain.
     */
    fun normalise(input: String): String? {
        var url = input.trimWhiteSpace()
        if (url.isEmpty() || url.hasWhiteSpace()) return null
        APP_SCHEMES.firstOrNull { url.startsWithAsciiIgnoringCase(it) }?.let {
            url =
                "https://" + url.substring(it.length)
        }
        if (url.startsWithAsciiIgnoringCase("feed:")) url = url.substring(5) // feed:https://…
        if (!url.contains("://")) return "https://$url"
        val scheme = url.substringBefore("://").asciiLowercase()
        return url.takeIf { scheme == "http" || scheme == "https" }
    }
}
