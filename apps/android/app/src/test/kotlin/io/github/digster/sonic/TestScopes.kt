package io.github.digster.sonic

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.job
import kotlinx.coroutines.withTimeout

/**
 * Ends what runs in this scope and waits until it has stopped: before its database is closed, say.
 *
 * `cancel()` alone does not wait. A query that was under way then meets a closed database, and its
 * error is told to whichever test comes next, which fails for it.
 */
suspend fun CoroutineScope.cancelAndWait() {
    val work = this.coroutineContext.job
    withTimeout(10_000) { work.cancelAndJoin() }
}
