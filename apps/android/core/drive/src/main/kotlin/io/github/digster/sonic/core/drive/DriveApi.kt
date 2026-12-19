package io.github.digster.sonic.core.drive

import java.io.IOException
import java.time.Instant

/**
 * A file or folder in the owner's Drive, with what sync needs of it.
 *
 * [md5] is Drive's checksum of the content: sync compares it with the one it
 * last saw to skip downloading a file nobody changed. Folders have none.
 */
data class DriveFile(
    val id: String,
    val name: String,
    val md5: String? = null,
    val createdTime: Instant? = null,
    val modifiedTime: Instant? = null,
    val trashed: Boolean = false,
)

/**
 * Why a Drive request failed. [retryable] failures (the network, Drive being
 * busy or down) are worth trying again later; the others need the owner.
 */
sealed class DriveException(
    message: String,
    cause: Throwable? = null,
) : IOException(message, cause) {
    open val retryable: Boolean get() = false

    /** Access was refused or has lapsed: the owner has to sign in again. */
    class SignInRequired(
        message: String = "Google sign-in is needed again",
        cause: Throwable? = null,
    ) : DriveException(message, cause)

    /**
     * Drive refused for a reason sign-in does not fix, such as the Drive API not
     * being turned on in the Cloud project or the Drive being full. [reason] is
     * Drive's own code (`accessNotConfigured`, `storageQuotaExceeded`, …).
     */
    class Refused(
        val code: Int,
        val reason: String?,
        message: String,
    ) : DriveException(message)

    /** The file or folder is gone (404). */
    class NotFound(
        message: String,
    ) : DriveException(message)

    /** Too many requests (429, or 403 with a rate-limit reason). */
    class RateLimited(
        val retryAfterSeconds: Long?,
    ) : DriveException("Drive asked to slow down") {
        override val retryable get() = true
    }

    /** No network, a timeout, or Drive failing (5xx). */
    class Unavailable(
        message: String,
        cause: Throwable? = null,
    ) : DriveException(message, cause) {
        override val retryable get() = true
    }

    /** Drive answered something Sonic cannot read. */
    class Malformed(
        message: String,
        cause: Throwable? = null,
    ) : DriveException(message, cause)
}

/**
 * Access tokens for Drive, from wherever the platform gets them (Google Play
 * services on Android). Kept behind an interface so the HTTP client and its
 * tests know nothing of sign-in.
 */
interface AccessTokens {
    /** A current token; throws [DriveException.SignInRequired] when only the owner can grant one. */
    suspend fun token(): String

    /** Forgets a token Drive refused, so the next [token] is a fresh one. */
    suspend fun invalidate(token: String)
}

/**
 * The few Drive operations sync uses, all within the one folder Sonic keeps
 * (plan, "The Drive folder"). With the drive.file scope Drive shows Sonic only
 * what Sonic created, so a search by name cannot find the owner's other files.
 */
interface DriveApi {
    /** The oldest folder called [name] that Sonic can see and that is not in the bin; null if none. */
    suspend fun findFolder(name: String): DriveFile?

    /** Creates a folder called [name] at the top of My Drive. */
    suspend fun createFolder(name: String): DriveFile

    /** A file or folder by id, in the bin or not; throws [DriveException.NotFound] when it is gone. */
    suspend fun file(id: String): DriveFile

    /** The files in a folder that are not in the bin, oldest first. */
    suspend fun listFiles(folderId: String): List<DriveFile>

    /** A file's content. */
    suspend fun download(fileId: String): ByteArray

    /** Creates a JSON file called [name] in the folder. */
    suspend fun create(
        folderId: String,
        name: String,
        content: ByteArray,
    ): DriveFile

    /** Replaces a file's content. */
    suspend fun update(
        fileId: String,
        content: ByteArray,
    ): DriveFile

    /** Moves a file to the bin, where the owner can still restore it. */
    suspend fun trash(fileId: String)

    /** The signed-in account's address, for Settings; null if Drive does not say. */
    suspend fun accountEmail(): String?

    /**
     * How far Google's clock is ahead of this device's, in milliseconds, from
     * the last answer that carried a date; null before any. Sync corrects its
     * change times by it (plan, "Sync edge cases": device clocks disagree).
     */
    fun serverClockOffsetMillis(): Long?
}
