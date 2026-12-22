package io.github.digster.sonic.core.data

import androidx.room.withTransaction
import io.github.digster.sonic.core.data.db.BookmarkEntity
import io.github.digster.sonic.core.data.db.BookmarkRow
import io.github.digster.sonic.core.data.db.RemovalEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.trimWhiteSpace
import kotlinx.coroutines.flow.Flow
import timber.log.Timber
import java.util.UUID

/**
 * Bookmarks (bookmarks.json): moments in episodes, with notes. Making one and
 * changing its note stamp `changedAt`; removing leaves a marker, so it goes on
 * other devices too. Each keeps the episode's details, as a saved episode does,
 * so it still says what it marks, and plays, once the show is unfollowed.
 */
class BookmarkRepository(
    private val db: SonicDatabase,
    private val clock: Clock = Clock.SYSTEM,
) {
    private val log get() = Timber.tag("sonic.app")

    /** Every bookmark, in no order (`BookmarkedEpisodes` puts them in one). */
    fun observeAll(): Flow<List<BookmarkRow>> = db.bookmarks().observeRows()

    fun observeCount(): Flow<Int> = db.bookmarks().observeCount()

    /** An episode's bookmarks, from its start to its end. */
    fun observe(ref: EpisodeRef): Flow<List<BookmarkEntity>> = db.bookmarks().observeForEpisode(ref.podcastId, ref.guid)

    /** Marks a moment. An episode can have any number, at the same second too. Returns its id. */
    suspend fun add(
        ref: EpisodeRef,
        positionSec: Long,
        note: String? = null,
    ): String =
        db.withTransaction {
            val now = clock.nowMillis()
            val details = db.detailsToCache(ref)
            val id = UUID.randomUUID().toString()
            db.bookmarks().upsert(
                BookmarkEntity(
                    id = id,
                    podcastId = ref.podcastId,
                    episodeGuid = ref.guid,
                    positionSec = positionSec.coerceAtLeast(0),
                    note = cleanNote(note),
                    createdAt = now,
                    changedAt = now,
                    title = details.title,
                    podcastTitle = details.podcastTitle,
                    feedUrl = details.feedUrl,
                    enclosureUrl = details.audioUrl,
                    publishedAt = details.publishedAt,
                    durationSec = details.durationSec,
                ),
            )
            log.i("bookmarked %s at %d s", ref.guid, positionSec)
            id
        }

    /** Writes another note, or none. The same note again is no change. */
    suspend fun setNote(
        id: String,
        note: String?,
    ) = db.withTransaction {
        val bookmark = db.bookmarks().get(id) ?: return@withTransaction
        val clean = cleanNote(note)
        if (bookmark.note == clean) return@withTransaction
        db.bookmarks().upsert(bookmark.copy(note = clean, changedAt = clock.nowMillis()))
    }

    suspend fun remove(id: String) =
        db.withTransaction {
            db.bookmarks().get(id) ?: return@withTransaction
            db.bookmarks().delete(id)
            db.removals().upsert(RemovalEntity(KIND_BOOKMARKS, id, removedAt = clock.nowMillis()))
            log.i("removed bookmark %s", id)
        }

    companion object {
        /** The Drive file whose removal markers removed bookmarks leave. */
        const val KIND_BOOKMARKS = "bookmarks"

        /** The contract's limit, in code points. */
        const val MAX_NOTE_LENGTH = 10_000

        /** [note] as the contract takes it: trimmed, cut at its limit, and null when nothing is left. */
        fun cleanNote(note: String?): String? {
            val trimmed = note?.trimWhiteSpace().orEmpty()
            if (trimmed.isEmpty()) return null
            if (trimmed.codePointCount(0, trimmed.length) <= MAX_NOTE_LENGTH) return trimmed
            return trimmed.substring(0, trimmed.offsetByCodePoints(0, MAX_NOTE_LENGTH)).trimEnd()
        }
    }
}
