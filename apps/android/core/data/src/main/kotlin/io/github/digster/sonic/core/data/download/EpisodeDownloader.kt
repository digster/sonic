package io.github.digster.sonic.core.data.download

import io.github.digster.sonic.core.model.SecureAddress
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import timber.log.Timber
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.concurrent.TimeUnit

/**
 * Why a download stopped. [retryable] failures (the network dropped, the server
 * was busy) are worth another try later; the others (the file is gone, the
 * server sent a web page) are not.
 */
class DownloadException(
    message: String,
    val retryable: Boolean,
    cause: Throwable? = null,
) : IOException(message, cause)

/**
 * Fetches one audio file into [File] `target`, by way of `target.part`.
 *
 * A partial file from an earlier attempt is resumed with an HTTP Range request:
 * a 206 reply appends to it, a 200 reply (the server ignores ranges) starts it
 * again. The finished file is checked against the size the server gave, then
 * renamed into place, so `target` exists only when it is whole. This is what
 * lets the download run as short background jobs that the system may stop and
 * start again (WorkManager stops a job after about ten minutes).
 */
class EpisodeDownloader(
    private val client: OkHttpClient = defaultClient(),
) {
    private val log get() = Timber.tag("sonic.downloads")

    /**
     * Downloads [url] into [target] and returns its size. [onProgress] gets the
     * bytes so far and the total (null when unknown), at most every [progressEveryMillis].
     * Cancelling the calling coroutine interrupts the transfer and keeps the part file.
     */
    suspend fun download(
        url: String,
        target: File,
        progressEveryMillis: Long = 500,
        onProgress: (done: Long, total: Long?) -> Unit = { _, _ -> },
    ): Long =
        runInterruptible(Dispatchers.IO) {
            target.parentFile?.mkdirs()
            val part = File(target.path + PART_SUFFIX)
            val resumeFrom = if (part.exists()) part.length() else 0L
            val request =
                Request
                    .Builder()
                    .url(SecureAddress.of(url))
                    .header("User-Agent", USER_AGENT)
                    .apply { if (resumeFrom > 0) header("Range", "bytes=$resumeFrom-") }
                    .build()
            val response =
                try {
                    client.newCall(request).execute()
                } catch (error: IOException) {
                    throw DownloadException("network: ${error.message}", retryable = true, error)
                }
            response.use { save(it, part, resumeFrom, progressEveryMillis, onProgress) }
            if (target.exists()) target.delete()
            if (!part.renameTo(target)) throw DownloadException("could not move the file into place", retryable = true)
            log.d("downloaded %s (%d bytes)", url, target.length())
            target.length()
        }

    private fun save(
        response: Response,
        part: File,
        resumeFrom: Long,
        progressEveryMillis: Long,
        onProgress: (Long, Long?) -> Unit,
    ) {
        val append =
            when (response.code) {
                206 -> {
                    // The reply must start where the part file ends, or appending would corrupt it.
                    val range = parseContentRange(response.header("Content-Range"))
                    if (range == null || range.first != resumeFrom) {
                        part.delete()
                        throw DownloadException("the server resumed at the wrong place", retryable = true)
                    }
                    true
                }

                200 -> {
                    false
                }

                416 -> {
                    // The part file does not fit the file on the server (it changed): start again.
                    part.delete()
                    throw DownloadException("the file changed on the server", retryable = true)
                }

                else -> {
                    throw DownloadException("HTTP ${response.code}", retryable = response.code.isRetryableStatus())
                }
            }
        val contentType = response.header("Content-Type").orEmpty()
        if (contentType.startsWith("text/html", ignoreCase = true)) {
            // A sign-in page of a public Wi-Fi, or an error page sent with 200.
            throw DownloadException("the server sent a web page, not audio", retryable = true)
        }
        val body = response.body
        val start = if (append) resumeFrom else 0L
        val total =
            if (append) {
                parseContentRange(response.header("Content-Range"))?.second
            } else {
                body.contentLength().takeIf { it >= 0 }
            }
        var done = start
        var lastReport = 0L
        try {
            FileOutputStream(part, append).use { out ->
                body.byteStream().use { input ->
                    val buffer = ByteArray(BUFFER_BYTES)
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        out.write(buffer, 0, read)
                        done += read
                        val now = System.currentTimeMillis()
                        if (now - lastReport >= progressEveryMillis) {
                            lastReport = now
                            onProgress(done, total)
                        }
                    }
                }
            }
        } catch (error: IOException) {
            throw DownloadException("network: ${error.message}", retryable = true, error)
        }
        onProgress(done, total)
        if (total != null && done != total) {
            throw DownloadException("the download stopped at $done of $total bytes", retryable = true)
        }
    }

    companion object {
        const val PART_SUFFIX = ".part"
        private const val BUFFER_BYTES = 64 * 1024

        /** Generic on purpose: nothing about the listener goes to the publisher's server. */
        const val USER_AGENT = "Sonic/0.1 (podcast app; Android)"

        fun defaultClient(): OkHttpClient =
            OkHttpClient
                .Builder()
                .connectTimeout(20, TimeUnit.SECONDS)
                .readTimeout(60, TimeUnit.SECONDS)
                .followRedirects(true)
                .build()

        /** "bytes 100-199/1000" as (100, 1000); the total is null when it is "*". */
        internal fun parseContentRange(header: String?): Pair<Long, Long?>? {
            val match =
                Regex("""^bytes (\d+)-\d+/(\d+|\*)$""").matchEntire(header?.trim() ?: return null) ?: return null
            val start = match.groupValues[1].toLongOrNull() ?: return null
            return start to match.groupValues[2].toLongOrNull()
        }

        /** Busy, rate limited or broken for now: worth trying again later. */
        private fun Int.isRetryableStatus() = this == 408 || this == 429 || this >= 500
    }
}
