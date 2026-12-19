package io.github.digster.sonic.core.playback

/** An episode's identity in the library: the show id and the episode key. */
data class EpisodeRef(
    val podcastId: String,
    val guid: String,
)

/**
 * Media ids carry an [EpisodeRef] between the app and the service. A show id is
 * a 36-character UUID, so it comes first and the key (which may hold any
 * character) is everything after the separator.
 */
object MediaIds {
    private const val ID_LENGTH = 36

    fun encode(ref: EpisodeRef): String = "${ref.podcastId}/${ref.guid}"

    fun decode(mediaId: String): EpisodeRef? {
        if (mediaId.length <= ID_LENGTH + 1 || mediaId[ID_LENGTH] != '/') return null
        return EpisodeRef(mediaId.substring(0, ID_LENGTH), mediaId.substring(ID_LENGTH + 1))
    }
}
