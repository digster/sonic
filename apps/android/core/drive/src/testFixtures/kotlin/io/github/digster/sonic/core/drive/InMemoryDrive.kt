package io.github.digster.sonic.core.drive

import java.security.MessageDigest
import java.time.Instant

/**
 * A Drive that lives in memory, for the sync engine's tests: folders, files with
 * MD5 checksums like Drive's, the bin, and failures on demand. Each instance is
 * one owner's Drive; two engines sharing one stand for two devices. Not
 * thread-safe: tests use it from one coroutine at a time.
 */
class InMemoryDrive(
    /** Google's clock ahead of the device's, as [serverClockOffsetMillis] reports it. */
    var clockOffsetMillis: Long? = 0,
    val email: String = "owner@example.com",
) : DriveApi {
    data class Entry(
        val file: DriveFile,
        val parent: String?,
        val content: ByteArray?,
    )

    private val entries = LinkedHashMap<String, Entry>()
    private var nextId = 1
    private var tick = 0L

    /** Every operation, in order (`list`, `download:subscriptions.json`, …), for asserting what was sent. */
    val calls = mutableListOf<String>()

    /** Thrown by the next operation, then cleared. */
    var failNext: DriveException? = null

    /** Thrown by every operation until cleared. */
    var failAlways: DriveException? = null

    private val before = mutableMapOf<String, suspend () -> Unit>()

    /**
     * Runs [action] just before the next operation called [call], once: a change
     * that lands in the middle of a sync, or a request that takes its time.
     */
    fun before(
        call: String,
        action: suspend () -> Unit,
    ) {
        before[call] = action
    }

    override suspend fun findFolder(name: String): DriveFile? {
        record("findFolder")
        return entries.values
            .filter { it.content == null && it.file.name == name && !it.file.trashed }
            .map { it.file }
            .minWithOrNull(compareBy({ it.createdTime }, { it.id }))
    }

    override suspend fun createFolder(name: String): DriveFile {
        record("createFolder")
        return put(null, name, null)
    }

    override suspend fun file(id: String): DriveFile {
        record("file")
        return entries[id]?.file ?: throw DriveException.NotFound("no file $id")
    }

    override suspend fun listFiles(folderId: String): List<DriveFile> {
        record("list")
        return entries.values
            .filter { it.parent == folderId && !it.file.trashed }
            .map { it.file }
            .sortedWith(compareBy({ it.createdTime }, { it.id }))
    }

    override suspend fun download(fileId: String): ByteArray {
        val entry = entries[fileId] ?: throw DriveException.NotFound("no file $fileId")
        record("download:${entry.file.name}")
        return entry.content ?: throw DriveException.Refused(403, "fileNotDownloadable", "a folder")
    }

    override suspend fun create(
        folderId: String,
        name: String,
        content: ByteArray,
    ): DriveFile {
        record("create:$name")
        return put(folderId, name, content)
    }

    override suspend fun update(
        fileId: String,
        content: ByteArray,
    ): DriveFile {
        val entry = entries[fileId] ?: throw DriveException.NotFound("no file $fileId")
        record("update:${entry.file.name}")
        val file = entry.file.copy(md5 = md5(content), modifiedTime = now())
        entries[fileId] = entry.copy(file = file, content = content.copyOf())
        return file
    }

    override suspend fun trash(fileId: String) {
        val entry = entries[fileId] ?: throw DriveException.NotFound("no file $fileId")
        record("trash:${entry.file.name}")
        entries[fileId] = entry.copy(file = entry.file.copy(trashed = true))
    }

    override suspend fun accountEmail(): String {
        record("about")
        return email
    }

    override fun serverClockOffsetMillis(): Long? = clockOffsetMillis

    // Helpers for tests: what is stored, and changes made "by another device".

    /** A file's content by name in a folder, or null. */
    fun read(
        folderId: String,
        name: String,
    ): ByteArray? =
        entries.values
            .firstOrNull {
                it.parent == folderId && it.file.name == name && !it.file.trashed
            }?.content

    /** The files in a folder by name, in the bin or not. */
    fun names(folderId: String): List<String> = entries.values.filter { it.parent == folderId }.map { it.file.name }

    /** Writes a file as another device would, creating it when absent. */
    fun write(
        folderId: String,
        name: String,
        content: ByteArray,
    ): DriveFile {
        val existing = entries.values.firstOrNull { it.parent == folderId && it.file.name == name && !it.file.trashed }
        if (existing == null) return put(folderId, name, content)
        val file = existing.file.copy(md5 = md5(content), modifiedTime = now())
        entries[file.id] = existing.copy(file = file, content = content.copyOf())
        return file
    }

    /** Adds a file even if one of that name exists, as two devices creating it at once would. */
    fun addDuplicate(
        folderId: String,
        name: String,
        content: ByteArray,
    ): DriveFile = put(folderId, name, content)

    /** Moves anything to the bin, as the owner might in Drive. */
    fun trashById(id: String) {
        val entry = entries.getValue(id)
        entries[id] = entry.copy(file = entry.file.copy(trashed = true))
    }

    /** Deletes anything for good. */
    fun delete(id: String) {
        entries.remove(id)
    }

    private fun put(
        parent: String?,
        name: String,
        content: ByteArray?,
    ): DriveFile {
        val time = now()
        val file =
            DriveFile(
                id = "f${nextId++}",
                name = name,
                md5 = content?.let(::md5),
                createdTime = time,
                modifiedTime = time,
            )
        entries[file.id] = Entry(file, parent, content?.copyOf())
        return file
    }

    private suspend fun record(call: String) {
        calls += call
        before.remove(call)?.invoke()
        failAlways?.let { throw it }
        failNext?.let {
            failNext = null
            throw it
        }
    }

    // Distinct, increasing times, so "oldest first" is well defined.
    private fun now(): Instant = Instant.parse("2026-01-01T00:00:00Z").plusSeconds(tick++)

    companion object {
        fun md5(content: ByteArray): String =
            MessageDigest.getInstance("MD5").digest(content).joinToString("") { "%02x".format(it) }
    }
}
