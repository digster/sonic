package io.github.digster.sonic.core.playback

/**
 * Whether what is on a speaker is still the episode that this phone put there.
 *
 * Several devices can be connected to one speaker, and all of them hear how it is
 * doing. When the Mac takes an episode over, or plays another, the phone would go on
 * to follow it as its own: save the Mac's place for its episode, count the listening
 * twice, and start its own Up Next at the end. So an episode carries a note with the
 * device that looks after it ([NOTE]; the Mac's `OwnerNote`), whoever takes it over adds
 * another ahead of it in the queue, and the one that reads another's name lets go.
 */
internal class EpisodeOnSpeaker(
    /** This phone's name in the note. */
    private val owner: String,
) {
    private var mediaId: String? = null
    private var isLoading = false

    /** It is not ours any more; so it stays until another is loaded. */
    var isTaken = false
        private set

    /** An episode is on its way there. What the speaker says until it has it is about others. */
    fun loading(mediaId: String) {
        this.mediaId = mediaId
        isLoading = true
        isTaken = false
    }

    fun loaded() {
        isLoading = false
    }

    /** The speaker says that it has [mediaId], with the [note] that is on it. True when that is news of a loss. */
    fun hears(
        mediaId: String?,
        note: String?,
    ): Boolean {
        val ours = this.mediaId
        if (isTaken || isLoading || ours == null || mediaId == null) return false
        // Without a note it goes by the episode: another app that uses the same receiver leaves none.
        isTaken = mediaId != ours || (note != null && note != owner)
        return isTaken
    }

    companion object {
        const val NOTE = "sonicOwner"
    }
}
