package io.github.digster.sonic.core.model

/**
 * An episode's identity on every device: the show's id and the episode's key
 * (the contract's episodeGuid: the feed item's guid, else its enclosure URL).
 */
data class EpisodeRef(
    val podcastId: String,
    val guid: String,
)
