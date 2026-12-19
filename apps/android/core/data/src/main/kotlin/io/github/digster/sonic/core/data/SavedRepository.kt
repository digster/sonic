package io.github.digster.sonic.core.data

import androidx.room.withTransaction
import io.github.digster.sonic.core.data.db.EpisodeRow
import io.github.digster.sonic.core.data.db.RemovalEntity
import io.github.digster.sonic.core.data.db.SavedEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import timber.log.Timber

/**
 * Saved episodes (saved.json): a bookmark to come back to. Saving stamps
 * `savedAt` and `changedAt` and keeps a copy of the episode's details, so
 * another device can show it before it has the feed; unsaving leaves a
 * removal marker, so the unsave reaches other devices.
 */
class SavedRepository(
    private val db: SonicDatabase,
    private val clock: Clock = Clock.SYSTEM,
) {
    private val log get() = Timber.tag("sonic.app")

    /** Saved episodes, most recently saved first. */
    fun observeAll(): Flow<List<EpisodeRow>> = db.saved().observeRows()

    fun isSaved(ref: EpisodeRef): Flow<Boolean> = db.saved().observe(ref.podcastId, ref.guid).map { it != null }

    suspend fun setSaved(
        ref: EpisodeRef,
        saved: Boolean,
    ) = if (saved) save(ref) else unsave(ref)

    /** Saves an episode; saving one already saved changes nothing. */
    suspend fun save(ref: EpisodeRef) =
        db.withTransaction {
            if (db.saved().get(ref.podcastId, ref.guid) != null) return@withTransaction
            val now = clock.nowMillis()
            val episode = db.episodes().get(ref.podcastId, ref.guid)
            val podcast = db.podcasts().get(ref.podcastId)
            val cached = if (episode == null) db.cachedEpisode(ref.podcastId, ref.guid) else null
            db.saved().upsert(
                SavedEntity(
                    podcastId = ref.podcastId,
                    episodeGuid = ref.guid,
                    savedAt = now,
                    changedAt = now,
                    title = episode?.title ?: cached?.title,
                    podcastTitle = podcast?.title ?: cached?.podcastTitle,
                    feedUrl = podcast?.feedUrl,
                    enclosureUrl = episode?.enclosureUrl ?: cached?.audioUrl,
                    publishedAt = episode?.publishedAt,
                    durationSec = episode?.durationSec ?: cached?.durationSec,
                ),
            )
            db.removals().delete(KIND_SAVED, ref.podcastId, ref.guid)
            log.i("saved %s", ref.guid)
        }

    /** Unsaves an episode, leaving a removal marker for sync. */
    suspend fun unsave(ref: EpisodeRef) =
        db.withTransaction {
            db.saved().get(ref.podcastId, ref.guid) ?: return@withTransaction
            db.saved().delete(ref.podcastId, ref.guid)
            db.removals().upsert(RemovalEntity(KIND_SAVED, ref.podcastId, ref.guid, removedAt = clock.nowMillis()))
            log.i("unsaved %s", ref.guid)
        }

    companion object {
        /** The Drive file whose removal markers unsaved episodes leave. */
        const val KIND_SAVED = "saved"
    }
}
