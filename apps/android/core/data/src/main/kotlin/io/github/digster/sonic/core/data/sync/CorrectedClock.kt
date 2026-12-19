package io.github.digster.sonic.core.data.sync

import io.github.digster.sonic.core.data.Clock
import java.util.concurrent.atomic.AtomicLong

/**
 * The clock every synced change is stamped with (plan, "Sync edge cases":
 * device clocks disagree). It is this device's clock, moved forward when Drive
 * shows it running behind Google's, so this device's changes are not taken as
 * older than they are and lose to stale ones from another device.
 *
 * It only ever moves forward. A clock found running ahead is left as it is:
 * moving it back could stamp a new change earlier than the same device's
 * previous one, and the merge would then keep the previous one. Offsets under
 * [THRESHOLD_MILLIS] are noise (the Date header has whole seconds) and are
 * ignored too. Every reading is at least the one before, within the process.
 */
class CorrectedClock(
    private val base: Clock = Clock.SYSTEM,
) : Clock {
    @Volatile
    var offsetMillis: Long = 0
        private set

    private val last = AtomicLong(Long.MIN_VALUE)

    /** Takes Drive's latest measurement of Google's clock minus this one; null keeps the current offset. */
    fun setServerOffset(millis: Long?) {
        if (millis == null) return
        offsetMillis = if (millis >= THRESHOLD_MILLIS) millis else 0
    }

    override fun nowMillis(): Long = last.accumulateAndGet(base.nowMillis() + offsetMillis, ::maxOf)

    companion object {
        const val THRESHOLD_MILLIS = 2_000L
    }
}
