package io.github.digster.sonic.core.drive

import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonBool
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.JsonSyntaxException
import io.github.digster.sonic.core.sync.json.JsonValue
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.ResponseBody
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.time.Instant
import java.time.format.DateTimeParseException
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import java.util.logging.Logger

/**
 * [DriveApi] over Drive's REST API, version 3, with OkHttp. Every request
 * carries a token from [tokens]; a 401 drops that token and tries once more
 * with a fresh one before asking for sign-in. Answers are read with the
 * contract's strict JSON parser, and each one's Date header keeps the
 * estimate of Google's clock current.
 */
class DriveRestClient(
    private val tokens: AccessTokens,
    private val client: OkHttpClient = defaultClient(),
    private val baseUrl: HttpUrl = "https://www.googleapis.com/".toHttpUrl(),
    private val maxFileBytes: Long = 32L * 1024 * 1024,
) : DriveApi {
    private val clockOffset = AtomicReference<Long?>(null)

    override suspend fun findFolder(name: String): DriveFile? =
        list("name = '${quote(name)}' and mimeType = '$FOLDER_TYPE' and trashed = false").firstOrNull()

    override suspend fun createFolder(name: String): DriveFile {
        val metadata = json("name" to JsonString(name), "mimeType" to JsonString(FOLDER_TYPE))
        val url = endpoint("drive/v3/files").addQueryParameter("fields", FILE_FIELDS).build()
        return parseFile(sendJson(Request.Builder().url(url).post(metadata)))
    }

    override suspend fun file(id: String): DriveFile {
        val url =
            endpoint("drive/v3/files")
                .addPathSegment(id)
                .addQueryParameter("fields", FILE_FIELDS)
                .build()
        return parseFile(sendJson(Request.Builder().url(url).get()))
    }

    override suspend fun listFiles(folderId: String): List<DriveFile> =
        list("'${quote(folderId)}' in parents and trashed = false")

    override suspend fun download(fileId: String): ByteArray {
        val url =
            endpoint("drive/v3/files")
                .addPathSegment(fileId)
                .addQueryParameter("alt", "media")
                .build()
        return send(Request.Builder().url(url).get(), maxFileBytes)
    }

    override suspend fun create(
        folderId: String,
        name: String,
        content: ByteArray,
    ): DriveFile {
        val metadata =
            json(
                "name" to JsonString(name),
                "parents" to JsonArray(listOf(JsonString(folderId))),
                "mimeType" to JsonString(JSON_TYPE),
            )
        // One request for metadata and content: Drive's "multipart" upload.
        val body =
            MultipartBody
                .Builder()
                .setType(MULTIPART_RELATED)
                .addPart(metadata)
                .addPart(content.toRequestBody(JSON_MEDIA))
                .build()
        val url =
            endpoint("upload/drive/v3/files")
                .addQueryParameter("uploadType", "multipart")
                .addQueryParameter("fields", FILE_FIELDS)
                .build()
        return parseFile(sendJson(Request.Builder().url(url).post(body)))
    }

    override suspend fun update(
        fileId: String,
        content: ByteArray,
    ): DriveFile {
        val url =
            endpoint("upload/drive/v3/files")
                .addPathSegment(fileId)
                .addQueryParameter("uploadType", "media")
                .addQueryParameter("fields", FILE_FIELDS)
                .build()
        return parseFile(sendJson(Request.Builder().url(url).patch(content.toRequestBody(JSON_MEDIA))))
    }

    override suspend fun trash(fileId: String) {
        val url =
            endpoint("drive/v3/files")
                .addPathSegment(fileId)
                .addQueryParameter("fields", "id")
                .build()
        sendJson(Request.Builder().url(url).patch(json("trashed" to JsonBool(true))))
    }

    override suspend fun accountEmail(): String? {
        val url =
            endpoint("drive/v3/about")
                .addQueryParameter("fields", "user(emailAddress)")
                .build()
        return (sendJson(Request.Builder().url(url).get())["user"] as? JsonObject)?.string("emailAddress")
    }

    override fun serverClockOffsetMillis(): Long? = clockOffset.get()

    /** Every page of a files.list query, oldest first (ties by id, so every device picks the same one). */
    private suspend fun list(query: String): List<DriveFile> {
        val files = mutableListOf<DriveFile>()
        var pageToken: String? = null
        do {
            val url =
                endpoint("drive/v3/files")
                    .addQueryParameter("q", query)
                    .addQueryParameter("spaces", "drive")
                    .addQueryParameter("orderBy", "createdTime")
                    .addQueryParameter("pageSize", "1000")
                    .addQueryParameter("fields", "nextPageToken,files($FILE_FIELDS)")
                    .apply { pageToken?.let { addQueryParameter("pageToken", it) } }
                    .build()
            val page = sendJson(Request.Builder().url(url).get())
            page.array("files").orEmpty().forEach { files += parseFile(it) }
            pageToken = page.string("nextPageToken")
        } while (pageToken != null)
        return files.sortedWith(compareBy<DriveFile, Instant?>(nullsLast()) { it.createdTime }.thenBy { it.id })
    }

    private fun endpoint(path: String): HttpUrl.Builder = baseUrl.newBuilder().addPathSegments(path)

    private suspend fun sendJson(request: Request.Builder): JsonObject {
        val bytes = send(request, MAX_JSON_BYTES)
        return try {
            StrictJsonParser.parse(bytes) as? JsonObject ?: throw DriveException.Malformed("not a JSON object")
        } catch (error: JsonSyntaxException) {
            throw DriveException.Malformed("Drive's answer is not JSON: ${error.message}", error)
        }
    }

    /** Sends with a token; on a 401, once more with a fresh one. Returns the body of a 2xx answer. */
    private suspend fun send(
        request: Request.Builder,
        maxBytes: Long,
    ): ByteArray {
        var token = tokens.token()
        var answer = execute(request.header("Authorization", "Bearer $token").build(), maxBytes)
        if (answer.code == 401) {
            log.info("Drive refused the token; trying a fresh one")
            tokens.invalidate(token)
            token = tokens.token()
            answer = execute(request.header("Authorization", "Bearer $token").build(), maxBytes)
            if (answer.code == 401) {
                tokens.invalidate(token)
                throw DriveException.SignInRequired("Drive refused a fresh sign-in")
            }
        }
        if (answer.code !in 200..299) throw failure(answer)
        return answer.body
    }

    private class Answer(
        val code: Int,
        val body: ByteArray,
        val retryAfter: String?,
    )

    private suspend fun execute(
        request: Request,
        maxBytes: Long,
    ): Answer =
        withContext(Dispatchers.IO) {
            try {
                client.newCall(request).execute().use { response ->
                    recordClock(response)
                    Answer(response.code, read(response.body, maxBytes), response.header("Retry-After"))
                }
            } catch (error: DriveException) {
                throw error
            } catch (error: IOException) {
                throw DriveException.Unavailable("could not reach Drive: ${error.message}", error)
            }
        }

    /** Google's time minus this device's, from the Date header, against the middle of the exchange. */
    private fun recordClock(response: Response) {
        val date = response.headers.getInstant("Date") ?: return
        val midpoint = (response.sentRequestAtMillis + response.receivedResponseAtMillis) / 2
        // The header has whole seconds: the server's time lies within the second it names.
        clockOffset.set(date.toEpochMilli() + 500 - midpoint)
    }

    private fun read(
        body: ResponseBody,
        maxBytes: Long,
    ): ByteArray {
        if (body.contentLength() > maxBytes) throw DriveException.Malformed("larger than $maxBytes bytes")
        val out = ByteArrayOutputStream()
        body.byteStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val read = input.read(buffer)
                if (read < 0) break
                out.write(buffer, 0, read)
                if (out.size() > maxBytes) throw DriveException.Malformed("larger than $maxBytes bytes")
            }
        }
        return out.toByteArray()
    }

    /** Drive's error answer as a [DriveException]: `{"error": {"message", "errors": [{"reason"}]}}`. */
    private fun failure(answer: Answer): DriveException {
        val error =
            try {
                (StrictJsonParser.parse(answer.body) as? JsonObject)?.get("error") as? JsonObject
            } catch (_: JsonSyntaxException) {
                null
            }
        val message = error?.string("message") ?: "Drive answered ${answer.code}"
        val reason = (error?.array("errors")?.firstOrNull() as? JsonObject)?.string("reason")
        log.warning("Drive answered ${answer.code} ($reason): $message")
        return when {
            answer.code == 429 || (answer.code == 403 && reason in RATE_LIMIT_REASONS) -> {
                DriveException.RateLimited(answer.retryAfter?.toLongOrNull())
            }

            answer.code == 403 && reason == "insufficientPermissions" -> {
                DriveException.SignInRequired("Drive access was not granted")
            }

            answer.code == 404 -> {
                DriveException.NotFound(message)
            }

            answer.code >= 500 -> {
                DriveException.Unavailable("Drive answered ${answer.code}")
            }

            else -> {
                DriveException.Refused(answer.code, reason, message)
            }
        }
    }

    private fun parseFile(value: JsonValue?): DriveFile {
        val file = value as? JsonObject ?: throw DriveException.Malformed("a file is not an object")
        return DriveFile(
            id = file.string("id") ?: throw DriveException.Malformed("a file has no id"),
            name = file.string("name").orEmpty(),
            md5 = file.string("md5Checksum"),
            createdTime = instant(file.string("createdTime")),
            modifiedTime = instant(file.string("modifiedTime")),
            trashed = (file["trashed"] as? JsonBool)?.value ?: false,
        )
    }

    private fun instant(text: String?): Instant? =
        try {
            text?.let(Instant::parse)
        } catch (_: DateTimeParseException) {
            null
        }

    companion object {
        const val FOLDER_TYPE = "application/vnd.google-apps.folder"
        private const val JSON_TYPE = "application/json"
        private val JSON_MEDIA = "$JSON_TYPE; charset=UTF-8".toMediaType()
        private val MULTIPART_RELATED = "multipart/related".toMediaType()
        private const val FILE_FIELDS = "id,name,md5Checksum,createdTime,modifiedTime,trashed"
        private const val MAX_JSON_BYTES = 4L * 1024 * 1024
        private val RATE_LIMIT_REASONS = setOf("rateLimitExceeded", "userRateLimitExceeded")

        /** A generic client name: requests say nothing about the person listening. */
        const val USER_AGENT = "Sonic/0.1 (podcast app; Android)"

        // java.util.logging keeps this module free of Android; on the phone it lands in logcat.
        private val log: Logger = Logger.getLogger("sonic.drive")

        /** Drive's query language quotes with ' and escapes with a backslash. */
        internal fun quote(text: String): String = text.replace("\\", "\\\\").replace("'", "\\'")

        private fun json(vararg members: Pair<String, JsonValue>): RequestBody =
            CanonicalJson.write(JsonObject(mapOf(*members))).toRequestBody(JSON_MEDIA)

        fun defaultClient(): OkHttpClient =
            OkHttpClient
                .Builder()
                .connectTimeout(20, TimeUnit.SECONDS)
                .readTimeout(60, TimeUnit.SECONDS)
                .addInterceptor { chain ->
                    chain.proceed(
                        chain
                            .request()
                            .newBuilder()
                            .header("User-Agent", USER_AGENT)
                            .build(),
                    )
                }.build()
    }
}
