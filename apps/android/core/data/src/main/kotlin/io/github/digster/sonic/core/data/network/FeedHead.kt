package io.github.digster.sonic.core.data.network

/** The top of a feed, made whole again: what comes before the first item, with the elements it is in closed. */
internal object FeedHead {
    private val ITEM = "<item".toByteArray()
    private val END = "</channel></rss>".toByteArray()

    /** What is before the first item of [feed], as a feed without any; null while there is no item in it. */
    fun cut(feed: ByteArray): ByteArray? {
        val at =
            (0..feed.size - ITEM.size - 1).firstOrNull { start ->
                ITEM.indices.all { feed[start + it] == ITEM[it] } && feed[start + ITEM.size] in AFTER_NAME
            } ?: return null
        return feed.copyOf(at) + END
    }

    /** What can follow an element's name: white space, or the end of the tag. */
    private val AFTER_NAME = " \t\r\n>".toByteArray().toSet()
}
