package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.DigestEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.sync.DigestFiles
import io.github.digster.sonic.core.model.EpisodeDigest
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map

/**
 * What Sonic on the Mac made of episodes by listening to them. They come through Drive
 * (`DriveSync`); this phone only reads them.
 */
class DigestRepository(
    private val db: SonicDatabase,
) {
    fun observe(ref: EpisodeRef): Flow<EpisodeDigest?> =
        db
            .digests()
            .observe(ref.podcastId, ref.guid)
            .distinctUntilChanged()
            .map { it?.let(::digest) }

    suspend fun get(ref: EpisodeRef): EpisodeDigest? = db.digests().get(ref.podcastId, ref.guid)?.let(::digest)

    private fun digest(row: DigestEntity): EpisodeDigest? = DigestFiles.record(row)?.let(DigestFiles::digest)
}
