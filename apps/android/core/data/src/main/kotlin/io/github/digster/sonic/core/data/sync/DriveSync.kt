package io.github.digster.sonic.core.data.sync

import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.transcripts.TranscriptParagraph
import io.github.digster.sonic.core.drive.DriveApi
import io.github.digster.sonic.core.drive.DriveException
import io.github.digster.sonic.core.drive.DriveFile
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.sync.Guard
import io.github.digster.sonic.core.sync.Kind
import io.github.digster.sonic.core.sync.Merge
import io.github.digster.sonic.core.sync.MergeMode
import io.github.digster.sonic.core.sync.Normalise
import io.github.digster.sonic.core.sync.Outcome
import io.github.digster.sonic.core.sync.Timestamps
import io.github.digster.sonic.core.sync.Validator
import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import timber.log.Timber
import java.io.IOException
import java.time.Instant

/** Something about one Drive file that sync cannot settle alone. Other files sync regardless. */
sealed interface SyncIssue {
    val fileName: String

    /** Written by a newer Sonic: neither applied nor overwritten until this app is updated. */
    data class Newer(
        override val fileName: String,
    ) : SyncIssue

    /** Not a file this app can read; replaced by this device's copy only if the owner agrees. */
    data class Unreadable(
        override val fileName: String,
        val reason: String,
    ) : SyncIssue

    /** Drive's list would leave this device following none of its [showsHere] shows. */
    data class EmptyLibrary(
        val showsHere: Int,
    ) : SyncIssue {
        override val fileName get() = fileName(Kind.SUBSCRIPTIONS, null)
    }

    /** This device's own copy failed the contract's checks: a bug, so it is not uploaded. */
    data class CannotWrite(
        override val fileName: String,
        val reason: String,
    ) : SyncIssue
}

/** The owner's answer to a [SyncIssue], given to the next sync. */
sealed interface Approval {
    /** Replace an unreadable Drive file with this device's copy. */
    data class ReplaceUnreadable(
        val fileName: String,
    ) : Approval

    /** Apply a list that unfollows every show here. */
    data object EmptyLibrary : Approval
}

/** Records by kind: what a merge adds to one side. */
data class SyncCounts(
    val shows: Int = 0,
    val savedEpisodes: Int = 0,
    val playlists: Int = 0,
    val progress: Int = 0,
    val historyEntries: Int = 0,
    val bookmarks: Int = 0,
) {
    val total get() = shows + savedEpisodes + playlists + progress + historyEntries + bookmarks

    internal fun plus(
        kind: Kind,
        count: Int,
    ) = when (kind) {
        Kind.SUBSCRIPTIONS -> copy(shows = shows + count)

        Kind.SAVED -> copy(savedEpisodes = savedEpisodes + count)

        Kind.PLAYLISTS -> copy(playlists = playlists + count)

        Kind.PROGRESS -> copy(progress = progress + count)

        Kind.BOOKMARKS -> copy(bookmarks = bookmarks + count)

        Kind.HISTORY -> copy(historyEntries = historyEntries + count)

        // Made from the audio, and made again when they are lost: nothing to ask the owner about.
        Kind.DIGESTS, Kind.TRANSCRIPTS -> this
    }
}

data class SyncReport(
    val issues: List<SyncIssue> = emptyList(),
    /** Shows to read from their feeds: new on this device, or moved. */
    val toRefresh: List<String> = emptyList(),
    /** Files written to Drive. */
    val uploaded: List<String> = emptyList(),
    /** What the merge brought to this device, and what it sent (or, in a preview, would). */
    val addedHere: SyncCounts = SyncCounts(),
    val addedToDrive: SyncCounts = SyncCounts(),
    /** Whether each side held any records before the merge: the first connect asks only when both did. */
    val deviceHadData: Boolean = false,
    val driveHadData: Boolean = false,
    /** Keys left for the next sync because they changed here meanwhile. */
    val deferred: Int = 0,
    /**
     * [LocalSyncData.fingerprint] of exactly what this sync dealt with, file by
     * file. A change made while it ran (the player saving its place during an
     * upload) is not in it, so the next sync does not take that for sent. Null
     * after a preview, or when something was [deferred].
     */
    val fingerprint: String? = null,
)

/** The Sonic folder was deleted or put in the bin: sync stops until Drive is connected again. */
class SyncFolderGoneException(
    message: String,
) : IOException(message)

/** The Drive file name for a kind: `subscriptions.json`, `history-2026.json`. */
fun fileName(
    kind: Kind,
    year: Int?,
): String = if (kind == Kind.HISTORY) "history-$year.json" else "${kind.wireName}.json"

/**
 * One sync with the Drive folder: download, merge, apply, upload, per file
 * (plan, "How sync works"; schema/README.md, "Merging").
 *
 * For each file: Drive's copy is read (or taken from [cache] when its
 * checksum has not moved) and checked; a newer or unreadable copy is left
 * alone and reported. Duplicates that two devices created at once are merged
 * in and put in the bin. The merged result is applied to the database and,
 * when it differs from Drive's, uploaded. Every step can be repeated: a sync
 * cut short just runs again.
 *
 * Runs must not overlap; the app's coordinator serialises them.
 */
class DriveSync(
    private val local: LocalSyncData,
    private val drive: DriveApi,
    private val cache: SyncCache,
    private val clock: Clock,
    /** `generatedBy` in written files, e.g. `sonic-android/0.1.0`. */
    private val generatedBy: String,
) {
    private val log get() = Timber.tag("sonic.sync")

    /** What a first connect would do, changing nothing on either side. */
    suspend fun preview(folderId: String): SyncReport =
        run(folderId, MergeMode.FIRST_CONNECT, emptySet(), commit = false)

    suspend fun sync(
        folderId: String,
        mode: MergeMode,
        approvals: Set<Approval> = emptySet(),
    ): SyncReport = run(folderId, mode, approvals, commit = true)

    /** An episode's transcript, which the Mac made; null when the folder has none. */
    suspend fun transcript(
        folderId: String,
        ref: EpisodeRef,
    ): List<TranscriptParagraph>? {
        val name = DigestFiles.transcriptName(ref)
        val file = drive.listFiles(folderId).firstOrNull { it.name == name } ?: return null
        return DigestFiles.paragraphs(drive.download(file.id), ref)
    }

    /** One Drive file: a keyed kind, or one year of history. */
    private class Target(
        val kind: Kind,
        val year: Int?,
    ) {
        val name = fileName(kind, year)
    }

    private suspend fun run(
        folderId: String,
        mode: MergeMode,
        approvals: Set<Approval>,
        commit: Boolean,
    ): SyncReport {
        val folder =
            try {
                drive.file(folderId)
            } catch (_: DriveException.NotFound) {
                throw SyncFolderGoneException("the Sonic folder is no longer in Drive")
            }
        if (folder.trashed) throw SyncFolderGoneException("the Sonic folder is in Drive's bin")
        val listed = drive.listFiles(folderId).groupBy { it.name }
        val remoteYears =
            listed.keys
                .mapNotNull {
                    HISTORY_NAME
                        .matchEntire(it)
                        ?.groupValues
                        ?.get(1)
                        ?.toInt()
                }.filter { it in LocalSyncData.MIN_YEAR..LocalSyncData.MAX_YEAR }
        val targets =
            Kind.MERGED.map { Target(it, null) } +
                (local.historyYears() + remoteYears).sorted().map { Target(Kind.HISTORY, it) }

        val written = mutableSetOf<String>()
        val digests = mutableMapOf<String, String?>()
        var report = SyncReport()
        for (target in targets) {
            report =
                syncFile(
                    target,
                    folderId,
                    listed[target.name].orEmpty(),
                    mode,
                    approvals,
                    commit,
                    written,
                    digests,
                    report,
                )
        }
        if (commit) {
            if (report.deferred == 0) report = report.copy(fingerprint = LocalSyncData.combine(digests))
            cache.retain(
                listed.values
                    .flatten()
                    .map { it.id }
                    .toSet() + written,
            )
        }
        log.i(
            "sync (%s%s): %d uploaded, %d here, %d to Drive, %d issues",
            mode,
            if (commit) "" else ", preview",
            report.uploaded.size,
            report.addedHere.total,
            report.addedToDrive.total,
            report.issues.size,
        )
        return report
    }

    private suspend fun syncFile(
        target: Target,
        folderId: String,
        files: List<DriveFile>,
        mode: MergeMode,
        approvals: Set<Approval>,
        commit: Boolean,
        written: MutableSet<String>,
        /** What this device holds of each file, as this sync left it (see [SyncReport.fingerprint]). */
        digests: MutableMap<String, String?>,
        report: SyncReport,
    ): SyncReport {
        val primary = files.firstOrNull()
        val duplicates = files.drop(1)

        // Drive's copies, checked as schema/README.md "Reading a file" says.
        var remote: JsonObject? = null
        for (file in files) {
            val bytes =
                cache.get(file.id, file.md5) ?: drive.download(file.id).also { cache.put(file.id, file.md5, it) }
            val result = Validator.validate(target.kind, bytes, target.year)
            when (result.outcome) {
                Outcome.NEWER -> {
                    log.w("%s was written by a newer Sonic; left alone", target.name)
                    digests[target.name] = local.digest(local.snapshot(target.kind, target.year))
                    return report.copy(issues = report.issues + SyncIssue.Newer(target.name))
                }

                Outcome.INVALID -> {
                    val reason = result.errors.firstOrNull() ?: "unreadable"
                    log.w("%s on Drive is unreadable: %s", target.name, reason)
                    if (Approval.ReplaceUnreadable(target.name) !in approvals) {
                        digests[target.name] = local.digest(local.snapshot(target.kind, target.year))
                        return report.copy(issues = report.issues + SyncIssue.Unreadable(target.name, reason))
                    }
                    // The owner agreed: this copy is ignored, and overwritten below.
                }

                Outcome.VALID -> {
                    // Two devices that created the file at once: fold every copy in.
                    val document = result.document!!
                    remote =
                        remote?.let { Merge.merge(target.kind, document, it, now(), MergeMode.SYNC).document }
                            ?: document
                }
            }
        }

        val snapshot = local.snapshot(target.kind, target.year, cache.topLevel(target.name))
        digests[target.name] = local.digest(snapshot)
        val merge = Merge.merge(target.kind, snapshot.document, remote, now(), mode)
        if (merge.guard == Guard.CONFIRM_EMPTY_LIBRARY && Approval.EmptyLibrary !in approvals) {
            log.w("Drive's list would unfollow every show here; waiting for the owner")
            return report.copy(issues = report.issues + SyncIssue.EmptyLibrary(snapshot.recordKeys.size))
        }

        val mergedKeys = recordKeys(target.kind, merge.document)
        val remoteKeys = remote?.let { recordKeys(target.kind, it) }.orEmpty()
        var next =
            report.copy(
                addedHere = report.addedHere.plus(target.kind, (mergedKeys - snapshot.recordKeys).size),
                addedToDrive = report.addedToDrive.plus(target.kind, (mergedKeys - remoteKeys).size),
                deviceHadData = report.deviceHadData || snapshot.recordKeys.isNotEmpty(),
                driveHadData = report.driveHadData || remoteKeys.isNotEmpty(),
            )
        if (!commit) return next

        cache.setTopLevel(target.name, merge.document.without(target.kind.knownTopLevel))
        val unchangedHere =
            CanonicalJson.write(merge.document) ==
                CanonicalJson.write(Normalise.document(target.kind, snapshot.document))
        if (!unchangedHere) {
            val applied = local.apply(snapshot, merge.document)
            digests[target.name] = applied.digest
            next = next.copy(toRefresh = next.toRefresh + applied.toRefresh, deferred = next.deferred + applied.skipped)
        }

        // An unreadable copy the owner agreed to replace, or duplicates folded in, always need writing.
        val upload = merge.uploadNeeded || duplicates.isNotEmpty() || (primary != null && remote == null)
        if (!upload) return next
        val bytes =
            when (val encoded = encode(target, merge.document)) {
                is Encoded.Bytes -> encoded.content

                is Encoded.Invalid -> return next.copy(
                    issues =
                        next.issues + SyncIssue.CannotWrite(target.name, encoded.reason),
                )
            }
        val file = if (primary == null) drive.create(folderId, target.name, bytes) else drive.update(primary.id, bytes)
        cache.put(file.id, file.md5, bytes)
        written += file.id
        // Their records are in the copy just written; the bin keeps them should anything be amiss.
        duplicates.forEach {
            log.i("%s: putting a duplicate (%s) in the bin", target.name, it.id)
            drive.trash(it.id)
        }
        return next.copy(uploaded = next.uploaded + target.name)
    }

    private sealed interface Encoded {
        class Bytes(
            val content: ByteArray,
        ) : Encoded

        class Invalid(
            val reason: String,
        ) : Encoded
    }

    /** The file as uploaded: the merged document with this writer's header, canonical, and checked. */
    private fun encode(
        target: Target,
        document: JsonObject,
    ): Encoded {
        val withHeader =
            document
                .with("updatedAt", JsonString(Timestamps.format(now())))
                .with("generatedBy", JsonString(generatedBy))
        val bytes = Normalise.write(target.kind, withHeader).toByteArray(Charsets.UTF_8)
        val check = Validator.validate(target.kind, bytes, target.year)
        if (check.outcome == Outcome.VALID) return Encoded.Bytes(bytes)
        log.e("refusing to upload %s, it fails the contract: %s", target.name, check.errors.take(3))
        return Encoded.Invalid(check.errors.firstOrNull() ?: "invalid")
    }

    private fun recordKeys(
        kind: Kind,
        document: JsonObject,
    ): Set<List<String>> =
        document
            .array(kind.records)
            .orEmpty()
            .map { record ->
                if (kind ==
                    Kind.HISTORY
                ) {
                    listOf((record as JsonObject).string("id")!!)
                } else {
                    kind.key(record as JsonObject)!!
                }
            }.toSet()

    private fun now(): Instant = Instant.ofEpochMilli(clock.nowMillis())

    private companion object {
        val HISTORY_NAME = Regex("history-([0-9]{4})\\.json")
    }
}
