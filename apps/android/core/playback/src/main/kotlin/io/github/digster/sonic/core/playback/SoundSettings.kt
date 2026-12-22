package io.github.digster.sonic.core.playback

/** What is done to the sound of every episode, on this device. */
data class SoundSettings(
    /** Pauses are shortened (Media3's silence skipping). */
    val trimSilence: Boolean = false,
    /** Speech comes up to one level ([VoiceBoost]). */
    val voiceBoost: Boolean = false,
)
