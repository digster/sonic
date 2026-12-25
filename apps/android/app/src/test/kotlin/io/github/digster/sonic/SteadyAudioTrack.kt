package io.github.digster.sonic

import android.media.AudioTrack
import org.robolectric.annotation.Implementation
import org.robolectric.annotation.Implements
import org.robolectric.shadows.ShadowAudioTrack

/**
 * An audio track with which short files play by Robolectric's clock, a second in a second.
 *
 * Robolectric's own says that all it was given has been heard. That mostly does no harm: ExoPlayer
 * hands over a file of a few seconds in one go, is told that this was all of it, and from there on
 * counts by the clock. But the audio and the word that it was the last come from another thread,
 * one after the other. When the player looks where it is in between, it believes the track: the
 * episode is at its end at once, and what a test wanted to hear played was jumped over.
 *
 * This one has heard nothing yet, whenever it is asked, so there is nothing to believe before the
 * counting begins. A file must fit the player's buffer (some 50 seconds), or it never does.
 *
 * To use it: `@Config(shadows = [SteadyAudioTrack::class])`.
 */
@Implements(AudioTrack::class)
class SteadyAudioTrack : ShadowAudioTrack() {
    @Implementation
    override fun getPlaybackHeadPosition(): Int = 0
}
