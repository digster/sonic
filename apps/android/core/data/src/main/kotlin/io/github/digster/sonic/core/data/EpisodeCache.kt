package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.EpisodeRef

/**
 * An episode's details as a playlist item, saved entry or bookmark carries them (the
 * contract's episodeCache): what shows and plays an episode the library does
 * not have, because its show is not followed.
 */
data class CachedEpisode(
    val title: String?,
    val podcastTitle: String?,
    /** The show's feed: how it could be followed. */
    val feedUrl: String?,
    /** Null when no copy knows it: the episode can then be listed, not played. */
    val audioUrl: String?,
    val publishedAt: Long?,
    val durationSec: Long?,
)

/**
 * The details some playlist, saved entry or bookmark keeps of an episode, if any
 * does. A copy that knows the audio address comes before one that does not, since
 * only that one can play; between equals, a playlist's comes first and a bookmark's last.
 */
internal suspend fun SonicDatabase.cachedEpisode(
    podcastId: String,
    guid: String,
): CachedEpisode? {
    val item =
        playlists().cachedItem(podcastId, guid)?.let {
            CachedEpisode(it.title, it.podcastTitle, it.feedUrl, it.enclosureUrl, it.publishedAt, it.durationSec)
        }
    if (item?.audioUrl != null) return item
    val saved =
        saved().get(podcastId, guid)?.let {
            CachedEpisode(it.title, it.podcastTitle, it.feedUrl, it.enclosureUrl, it.publishedAt, it.durationSec)
        }
    if (saved?.audioUrl != null) return saved
    val bookmark =
        bookmarks().cached(podcastId, guid)?.let {
            CachedEpisode(it.title, it.podcastTitle, it.feedUrl, it.enclosureUrl, it.publishedAt, it.durationSec)
        }
    return if (bookmark?.audioUrl != null) bookmark else item ?: saved ?: bookmark
}

/**
 * The details to keep with a new playlist item or saved entry, so the episode
 * can be shown and played without its feed. The library's copy comes first,
 * field by field; what it lacks comes from an earlier copy, so an episode of a
 * show that is not followed takes its details along.
 */
internal suspend fun SonicDatabase.detailsToCache(ref: EpisodeRef): CachedEpisode {
    val episode = episodes().get(ref.podcastId, ref.guid)
    val podcast = podcasts().get(ref.podcastId)
    val cached = if (episode == null || podcast == null) cachedEpisode(ref.podcastId, ref.guid) else null
    return CachedEpisode(
        title = episode?.title ?: cached?.title,
        podcastTitle = podcast?.title ?: cached?.podcastTitle,
        feedUrl = podcast?.feedUrl ?: cached?.feedUrl,
        audioUrl = episode?.enclosureUrl ?: cached?.audioUrl,
        publishedAt = episode?.publishedAt ?: cached?.publishedAt,
        durationSec = episode?.durationSec ?: cached?.durationSec,
    )
}
