package io.github.digster.sonic.core.data

import androidx.room.withTransaction
import io.github.digster.sonic.core.data.db.QueueEntity
import io.github.digster.sonic.core.data.db.QueueRow
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.Flow

/**
 * Up Next: the episodes to play after the current one. It stays on this device
 * (decision D8: the queue changes too often to merge cleanly between devices).
 *
 * Every change rewrites the whole list in one transaction, which keeps the
 * positions dense (0, 1, 2…) and an episode in the queue at most once. The
 * queue holds tens of entries, so this costs nothing that matters.
 */
class QueueRepository(
    private val db: SonicDatabase,
) {
    fun observe(): Flow<List<QueueRow>> = db.queue().observeRows()

    suspend fun entries(): List<EpisodeRef> = db.queue().all().map { EpisodeRef(it.podcastId, it.episodeGuid) }

    /** Plays [ref] after the current episode, moving it there if it is already queued. */
    suspend fun playNext(ref: EpisodeRef) = edit { listOf(ref) + it.minus(ref) }

    /**
     * Puts [refs] at the front, in order, ahead of what was already queued: how a
     * playlist plays through without losing the queue the listener built.
     */
    suspend fun playNextAll(refs: List<EpisodeRef>) =
        edit { current ->
            val first = refs.distinct()
            first + current.minus(first.toSet())
        }

    /** Plays [ref] after everything queued, moving it there if it is already queued. */
    suspend fun playLast(ref: EpisodeRef) = edit { it.minus(ref) + ref }

    suspend fun remove(ref: EpisodeRef) = edit { it.minus(ref) }

    /** Moves the entry at [from] to [to] (indexes in the current order). */
    suspend fun move(
        from: Int,
        to: Int,
    ) = edit { current ->
        if (from !in current.indices || to !in current.indices) return@edit current
        current.toMutableList().apply { add(to, removeAt(from)) }
    }

    /** Replaces the queue, for example with the rest of a playlist; duplicates keep their first place. */
    suspend fun replace(refs: List<EpisodeRef>) = edit { refs.distinct() }

    suspend fun clear() = edit { emptyList() }

    /** Takes the first entry off the queue: the episode to play next, or null if there is none. */
    suspend fun popNext(): EpisodeRef? =
        db.withTransaction {
            val current = entries()
            val next = current.firstOrNull() ?: return@withTransaction null
            write(current.drop(1))
            next
        }

    private suspend fun edit(change: (List<EpisodeRef>) -> List<EpisodeRef>) =
        db.withTransaction {
            write(change(entries()))
        }

    private suspend fun write(refs: List<EpisodeRef>) {
        db.queue().clear()
        db.queue().insert(refs.mapIndexed { index, ref -> QueueEntity(index, ref.podcastId, ref.guid) })
    }
}
