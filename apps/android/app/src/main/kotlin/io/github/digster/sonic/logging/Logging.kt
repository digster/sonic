package io.github.digster.sonic.logging

import android.util.Log
import timber.log.Timber

/**
 * Log categories shared with the Mac app (os.Logger categories of the same names), so
 * a problem can be followed across both. Use as `LogCategory.SYNC.log.i("…")`; in
 * Logcat, filter with `tag:sonic.`.
 */
enum class LogCategory {
    APP,
    SYNC,
    FEED,
    PLAYER,
    DOWNLOADS,
    SEARCH,
    ;

    val tag: String = "sonic.${name.lowercase()}"

    /** A Timber tree tagged with this category, for one log call. */
    val log: Timber.Tree get() = Timber.tag(tag)
}

/**
 * Release builds log info and above to Logcat. There is no crash reporter or remote
 * logging (requirement R1), so Logcat over ADB is how a release build is debugged.
 */
class ReleaseTree : Timber.DebugTree() {
    override fun isLoggable(
        tag: String?,
        priority: Int,
    ): Boolean = priority >= Log.INFO
}

/** Installs logging once, at process start. */
object Logging {
    fun install(debug: Boolean) {
        if (Timber.treeCount > 0) return
        Timber.plant(if (debug) Timber.DebugTree() else ReleaseTree())
    }
}
