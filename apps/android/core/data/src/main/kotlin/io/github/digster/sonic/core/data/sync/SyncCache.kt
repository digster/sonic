package io.github.digster.sonic.core.data.sync

import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonSyntaxException
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import java.io.File
import java.io.IOException
import java.security.MessageDigest

/**
 * The last copy of each Drive file this device read or wrote, kept in its own
 * storage. A file whose checksum on Drive still matches the copy is not
 * downloaded again (plan, "How sync works"). Also keeps each file's unknown
 * top-level fields, which belong to no table.
 *
 * Plain files rather than database rows: a file can be a megabyte or more,
 * past what one row should hold, and losing the cache only costs a download.
 */
class SyncCache(
    private val directory: File,
) {
    /** The bytes last seen for [driveId], if Drive's checksum is still [md5]. */
    @Synchronized
    fun get(
        driveId: String,
        md5: String?,
    ): ByteArray? {
        if (md5 == null) return null
        val stored = read(md5File(driveId))?.toString(Charsets.UTF_8) ?: return null
        return if (stored == md5) read(contentFile(driveId)) else null
    }

    @Synchronized
    fun put(
        driveId: String,
        md5: String?,
        content: ByteArray,
    ) {
        write(contentFile(driveId), content)
        if (md5 != null) write(md5File(driveId), md5.toByteArray()) else md5File(driveId).delete()
    }

    /** Forgets the copies of files not in [driveIds]: gone from Drive, or replaced. */
    @Synchronized
    fun retain(driveIds: Set<String>) {
        val keep = driveIds.map(::safeName).toSet()
        files().listFiles()?.forEach { if (it.name.substringBeforeLast('.') !in keep) it.delete() }
    }

    /** The unknown top-level fields of the file called [name], from the last sync. */
    @Synchronized
    fun topLevel(name: String): JsonObject? =
        read(File(directory, "top-$name"))?.let {
            try {
                StrictJsonParser.parse(it) as? JsonObject
            } catch (_: JsonSyntaxException) {
                null
            }
        }

    @Synchronized
    fun setTopLevel(
        name: String,
        fields: JsonObject,
    ) {
        val file = File(directory, "top-$name")
        if (fields.members.isEmpty()) file.delete() else write(file, CanonicalJson.write(fields).toByteArray())
    }

    /** Forgets everything: on disconnecting, or connecting to another folder. */
    @Synchronized
    fun clear() {
        directory.deleteRecursively()
    }

    private fun files() = File(directory, "files")

    private fun contentFile(id: String) = File(files(), "${safeName(id)}.json")

    private fun md5File(id: String) = File(files(), "${safeName(id)}.md5")

    private fun read(file: File): ByteArray? =
        try {
            if (file.isFile) file.readBytes() else null
        } catch (_: IOException) {
            null
        }

    /** Written beside the target and renamed over it, so a crash never leaves half a file. */
    private fun write(
        file: File,
        content: ByteArray,
    ) {
        file.parentFile?.mkdirs()
        val temp = File(file.parentFile, "${file.name}.tmp")
        temp.writeBytes(content)
        if (!temp.renameTo(file)) {
            file.delete()
            if (!temp.renameTo(file)) throw IOException("could not write $file")
        }
    }

    private companion object {
        private val SAFE = Regex("[A-Za-z0-9_-]{1,100}")

        /** Drive ids are letters, digits, - and _; anything else is hashed rather than trusted as a file name. */
        fun safeName(id: String): String =
            if (SAFE.matches(id)) {
                id
            } else {
                MessageDigest.getInstance("SHA-256").digest(id.toByteArray()).joinToString("") { "%02x".format(it) }
            }
    }
}
