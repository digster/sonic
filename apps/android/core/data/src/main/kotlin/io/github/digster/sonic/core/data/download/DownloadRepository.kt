package io.github.digster.sonic.core.data.download

import androidx.room.withTransaction
import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.RefreshResult
import io.github.digster.sonic.core.data.cachedEpisode
import io.github.digster.sonic.core.data.db.DownloadEntity
import io.github.digster.sonic.core.data.db.DownloadRow
import io.github.digster.sonic.core.data.db.DownloadState
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.Flow
import timber.log.Timber
import java.io.File
import java.security.MessageDigest

/**
 * Which new episodes a show downloads by itself: the contract's per-show
 * `autoDownload` (off, latest, all), with the device's setting as the default
 * for shows that have none.
 */
enum class AutoDownload(
    val value: String,
) {
    OFF("off"),
    LATEST("latest"),
    ALL("all"),
    ;

    /** The ones to fetch from a refresh's new episodes, given newest first. */
    fun pick(newestFirst: List<String>): List<String> =
        when (this) {
            OFF -> emptyList()
            LATEST -> newestFirst.take(1)
            ALL -> newestFirst
        }

    companion object {
        /** A stored value; null or unknown (written by a newer app) means "use the default". */
        fun of(value: String?): AutoDownload? = entries.firstOrNull { it.value == value }
    }
}

/**
 * The record of what is downloaded and the files themselves, kept in step.
 * Transfers are run elsewhere (a background job calls [started], [progress],
 * [finished] and [failed]); this class decides what to fetch and where it goes.
 */
class DownloadRepository(
    private val db: SonicDatabase,
    /** The app's own storage for audio: no permission needed, removed with the app. */
    val directory: File,
    private val clock: Clock = Clock.SYSTEM,
) {
    private val log get() = Timber.tag("sonic.downloads")

    fun observeRows(): Flow<List<DownloadRow>> = db.downloads().observeRows()

    fun observe(ref: EpisodeRef): Flow<DownloadEntity?> = db.downloads().observe(ref.podcastId, ref.guid)

    fun observeBytesOnDisk(): Flow<Long> = db.downloads().observeBytesOnDisk()

    /** Finished downloads of played episodes, for "remove after playing". */
    fun observePlayedDone(): Flow<List<DownloadEntity>> = db.downloads().observePlayedDone()

    suspend fun get(ref: EpisodeRef): DownloadEntity? = db.downloads().get(ref.podcastId, ref.guid)

    /** Downloads that should be running or waiting: what to schedule again after a restart. */
    suspend fun unfinished(): List<DownloadEntity> = db.downloads().unfinished()

    /**
     * Asks for an episode's audio. Returns the record to schedule, or null when
     * there is nothing to do: it is already here or on its way, or its audio
     * address is unknown. A failed download is asked for afresh.
     */
    suspend fun request(
        ref: EpisodeRef,
        automatic: Boolean = false,
    ): DownloadEntity? =
        db.withTransaction {
            val existing = db.downloads().get(ref.podcastId, ref.guid)
            if (existing != null && existing.state != DownloadState.FAILED) return@withTransaction null
            val url =
                db.episodes().get(ref.podcastId, ref.guid)?.enclosureUrl
                    ?: db.cachedEpisode(ref.podcastId, ref.guid)?.audioUrl
                    ?: return@withTransaction null
            val download =
                DownloadEntity(
                    podcastId = ref.podcastId,
                    episodeGuid = ref.guid,
                    url = url,
                    fileName = fileName(ref, url),
                    state = DownloadState.QUEUED,
                    requestedAt = clock.nowMillis(),
                    // A tap on an automatic one that failed makes it the listener's own.
                    automatic = automatic && existing?.automatic != false,
                )
            db.downloads().upsert(download)
            log.i("queued %s%s", ref.guid, if (automatic) " (automatic)" else "")
            download
        }

    /**
     * The episodes a set of refreshes should download by themselves: each show's
     * own choice, else [default]. Episodes already downloaded or played are skipped.
     */
    suspend fun automaticPicks(
        results: List<RefreshResult>,
        default: AutoDownload,
    ): List<EpisodeRef> =
        results
            .filter { it.error == null && it.newGuids.isNotEmpty() }
            .flatMap { result ->
                val mode = AutoDownload.of(db.podcasts().get(result.podcastId)?.autoDownload) ?: default
                mode.pick(result.newGuids).map { EpisodeRef(result.podcastId, it) }
            }.filter { ref ->
                db.downloads().get(ref.podcastId, ref.guid) == null &&
                    db.progress().get(ref.podcastId, ref.guid)?.played != true
            }

    suspend fun started(ref: EpisodeRef) = update(ref) { it.copy(state = DownloadState.DOWNLOADING, error = null) }

    suspend fun progress(
        ref: EpisodeRef,
        done: Long,
        total: Long?,
    ) = update(ref) {
        // A late progress report must not undo the end of the download.
        if (it.state !=
            DownloadState.DOWNLOADING
        ) {
            it
        } else {
            it.copy(bytesDone = done, bytesTotal = total ?: it.bytesTotal)
        }
    }

    suspend fun finished(
        ref: EpisodeRef,
        bytes: Long,
    ) = update(ref) {
        it.copy(state = DownloadState.DONE, bytesDone = bytes, bytesTotal = bytes, finishedAt = clock.nowMillis())
    }

    suspend fun failed(
        ref: EpisodeRef,
        reason: String,
    ) {
        log.w("download of %s failed: %s", ref.guid, reason)
        update(ref) { it.copy(state = DownloadState.FAILED, error = reason) }
        partFile(ref)?.delete()
    }

    /** Puts a running download back in line, as when the system stops its job to run it later. */
    suspend fun requeued(ref: EpisodeRef) =
        update(ref) { if (it.state == DownloadState.DOWNLOADING) it.copy(state = DownloadState.QUEUED) else it }

    /** Removes the record and the file, finished or not. */
    suspend fun remove(ref: EpisodeRef) {
        val download = db.downloads().get(ref.podcastId, ref.guid) ?: return
        db.downloads().delete(ref.podcastId, ref.guid)
        fileFor(download).delete()
        File(fileFor(download).path + EpisodeDownloader.PART_SUFFIX).delete()
        log.i("removed download of %s", ref.guid)
    }

    /** The finished file to play instead of streaming, if it is (still) there. */
    suspend fun localFile(ref: EpisodeRef): File? {
        val download = db.downloads().get(ref.podcastId, ref.guid) ?: return null
        if (download.state != DownloadState.DONE) return null
        return fileFor(download).takeIf { it.isFile }
    }

    /**
     * Brings records and files back in step: a finished download whose file has
     * gone (the listener cleared the app's storage) is forgotten, and files no
     * record points to are deleted. Returns how many of each it fixed.
     */
    suspend fun reconcile(): Pair<Int, Int> {
        var lost = 0
        for (download in db.downloads().done()) {
            if (!fileFor(download).isFile) {
                db.downloads().delete(download.podcastId, download.episodeGuid)
                lost++
            }
        }
        val known =
            (db.downloads().done() + db.downloads().unfinished())
                .flatMap { listOf(it.fileName, it.fileName + EpisodeDownloader.PART_SUFFIX) }
                .toSet()
        val strays = directory.listFiles().orEmpty().filter { it.isFile && it.name !in known }
        strays.forEach { it.delete() }
        if (lost + strays.size > 0) log.i("reconciled downloads: %d lost, %d stray files", lost, strays.size)
        return lost to strays.size
    }

    fun fileFor(download: DownloadEntity): File = File(directory, download.fileName)

    private suspend fun partFile(ref: EpisodeRef): File? =
        db.downloads().get(ref.podcastId, ref.guid)?.let { File(fileFor(it).path + EpisodeDownloader.PART_SUFFIX) }

    private suspend fun update(
        ref: EpisodeRef,
        change: (DownloadEntity) -> DownloadEntity,
    ) = db.withTransaction {
        val download = db.downloads().get(ref.podcastId, ref.guid) ?: return@withTransaction
        val changed = change(download)
        if (changed != download) db.downloads().upsert(changed)
    }

    companion object {
        /**
         * A file name that is safe on any file system and stable for the episode:
         * the show id, a hash of the GUID (GUIDs are often URLs), and the audio's
         * extension when the address has a plain one.
         */
        fun fileName(
            ref: EpisodeRef,
            url: String,
        ): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(ref.guid.toByteArray(Charsets.UTF_8))
            val hash = digest.take(12).joinToString("") { "%02x".format(it) }
            val path = url.substringBefore('?').substringBefore('#').substringAfterLast('/')
            val extension =
                path
                    .substringAfterLast('.', "")
                    .lowercase()
                    .takeIf { it.length in 1..5 && it.all { c -> c in 'a'..'z' || c in '0'..'9' } }
                    ?: "audio"
            return "${ref.podcastId}-$hash.$extension"
        }
    }
}
