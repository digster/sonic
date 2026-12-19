package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.SonicDatabase

/** An episode's details as a playlist item or saved entry carries them (the contract's episodeCache). */
internal data class CachedEpisode(
    val title: String?,
    val podcastTitle: String?,
    val audioUrl: String,
    val durationSec: Long?,
)

/**
 * The cached details of an episode the library does not have (its show is not
 * followed), when some cache knows its audio address: a playlist first, then saved.
 */
internal suspend fun SonicDatabase.cachedEpisode(
    podcastId: String,
    guid: String,
): CachedEpisode? {
    playlists().cachedWithAudio(podcastId, guid)?.let {
        return CachedEpisode(it.title, it.podcastTitle, it.enclosureUrl!!, it.durationSec)
    }
    return saved().cachedWithAudio(podcastId, guid)?.let {
        CachedEpisode(it.title, it.podcastTitle, it.enclosureUrl!!, it.durationSec)
    }
}
