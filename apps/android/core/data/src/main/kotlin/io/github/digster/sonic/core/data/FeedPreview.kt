package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.feed.Feed
import io.github.digster.sonic.core.feed.FeedItem

/**
 * A show as its feed describes it, read without following it: what a search
 * result's page shows before the listener decides.
 */
data class FeedPreview(
    /** The id the show would have once followed: compare it with the library's. */
    val podcastId: String,
    /** The address it would be followed at (the new one if the feed has moved). */
    val feedUrl: String,
    val title: String?,
    val author: String?,
    /** The show's description, HTML or plain text, as show notes are read. */
    val summary: String?,
    val imageUrl: String?,
    val link: String?,
    /** Every episode in the feed, newest first; undated ones last, in feed order. */
    val episodes: List<PreviewEpisode>,
) {
    companion object {
        internal fun of(
            feed: Feed,
            feedUrl: String,
        ): FeedPreview =
            FeedPreview(
                podcastId = feed.id.value,
                feedUrl = feedUrl,
                title = feed.title,
                author = feed.author,
                summary = feed.description,
                imageUrl = feed.imageUrl,
                link = feed.link,
                // sortedWith is stable, so undated items keep their feed order after the dated ones.
                episodes =
                    feed.items
                        .sortedWith(compareBy(nullsLast(reverseOrder())) { it.publishedAt })
                        .map(PreviewEpisode::of),
            )
    }
}

/** One episode of a previewed show. */
data class PreviewEpisode(
    /** The feed item's key (the contract's episode guid). */
    val key: String,
    val title: String?,
    val publishedAt: Long?,
    val durationSec: Long?,
) {
    companion object {
        internal fun of(item: FeedItem): PreviewEpisode =
            PreviewEpisode(item.key, item.title, item.publishedAt?.toEpochMilli(), item.durationSec)
    }
}

/** What reading a feed for a preview gave. */
sealed interface PreviewResult {
    data class Preview(
        val preview: FeedPreview,
    ) : PreviewResult

    /** The reason, written to be shown. */
    data class Failed(
        val reason: String,
    ) : PreviewResult
}
