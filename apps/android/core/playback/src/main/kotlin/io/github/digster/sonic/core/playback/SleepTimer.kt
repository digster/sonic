package io.github.digster.sonic.core.playback

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/** The sleep timer's setting. */
sealed interface SleepSetting {
    data object Off : SleepSetting

    /** Pause at [untilMillis] (wall clock), fading out over the last seconds. */
    data class At(
        val untilMillis: Long,
    ) : SleepSetting

    /** Pause when the current episode ends. */
    data object EndOfEpisode : SleepSetting

    /**
     * Pause when the chapter playing ends (offered only when the episode has
     * chapters). A seek moves the stop to the end of the chapter it lands in.
     */
    data object EndOfChapter : SleepSetting
}

/**
 * The sleep timer, shared by the screens (which set it) and the playback service
 * (which acts on it). Sonic runs in one process, so a process-wide state is
 * enough and no session command is needed.
 */
object SleepTimer {
    /** How long the volume takes to fade out before a timed pause. */
    const val FADE_MILLIS = 10_000L

    private val current = MutableStateFlow<SleepSetting>(SleepSetting.Off)
    val setting: StateFlow<SleepSetting> = current.asStateFlow()

    fun set(setting: SleepSetting) {
        current.value = setting
    }

    fun minutesFromNow(
        minutes: Int,
        nowMillis: Long = System.currentTimeMillis(),
    ) = set(SleepSetting.At(nowMillis + minutes * 60_000L))

    /** The volume (0 to 1) with [remainingMillis] left: full, then a straight fade to silence. */
    fun volume(remainingMillis: Long): Float = (remainingMillis.toFloat() / FADE_MILLIS).coerceIn(0f, 1f)
}
