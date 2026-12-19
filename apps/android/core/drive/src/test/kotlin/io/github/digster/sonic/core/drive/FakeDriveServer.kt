package io.github.digster.sonic.core.drive

import io.github.digster.sonic.core.sync.json.CanonicalJson
import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonBool
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.JsonValue
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import kotlinx.coroutines.runBlocking
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.RecordedRequest
import okhttp3.MultipartReader
import okio.Buffer
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.ArrayDeque

/**
 * Drive's REST API, as far as Sonic uses it, served from an [InMemoryDrive]:
 * the plan's "fake Drive server for the HTTP layer". It checks the bearer
 * token, parses the two query forms Sonic sends, reads multipart uploads,
 * pages lists [pageSize] at a time and dates every answer with [serverTime].
 */
class FakeDriveServer(
    val drive: InMemoryDrive = InMemoryDrive(),
    var validToken: String = "good",
    private val pageSize: Int = 2,
) : Dispatcher() {
    /** Answers sent before any real handling, one per request. */
    val queued = ArrayDeque<MockResponse>()

    /** What the Date header says. */
    var serverTime: () -> Instant = { Instant.now() }

    val requests = mutableListOf<RecordedRequest>()

    @Synchronized
    override fun dispatch(request: RecordedRequest): MockResponse {
        requests += request
        queued.pollFirst()?.let { return it }
        if (request.headers["Authorization"] != "Bearer $validToken") {
            return error(401, "authError", "Invalid Credentials")
        }
        return try {
            runBlocking { route(request) }
        } catch (missing: DriveException.NotFound) {
            error(404, "notFound", missing.message.orEmpty())
        }
    }

    private suspend fun route(request: RecordedRequest): MockResponse {
        val url = request.url
        val segments = url.pathSegments
        val body = request.body?.utf8()
        return when {
            request.method == "GET" && url.encodedPath == "/drive/v3/about" -> {
                json(obj("user" to obj("emailAddress" to JsonString(drive.email))))
            }

            request.method == "GET" && url.encodedPath == "/drive/v3/files" -> {
                list(url.queryParameter("q")!!, url.queryParameter("pageToken"))
            }

            request.method == "GET" && segments.size == 4 && url.queryParameter("alt") == "media" -> {
                ok().body(Buffer().write(drive.download(segments[3]))).build()
            }

            request.method == "GET" && segments.size == 4 -> {
                json(fileJson(drive.file(segments[3])))
            }

            request.method == "POST" && url.encodedPath == "/drive/v3/files" -> {
                val metadata = parse(body!!)
                check(metadata.string("mimeType") == DriveRestClient.FOLDER_TYPE)
                json(fileJson(drive.createFolder(metadata.string("name")!!)))
            }

            request.method == "POST" && url.encodedPath == "/upload/drive/v3/files" -> {
                check(url.queryParameter("uploadType") == "multipart")
                val boundary = request.headers["Content-Type"]!!.substringAfter("boundary=")
                val parts = mutableListOf<ByteArray>()
                MultipartReader(Buffer().write(request.body!!), boundary).use { reader ->
                    while (true) {
                        val part = reader.nextPart() ?: break
                        parts += part.body.readByteArray()
                    }
                }
                val metadata = parse(String(parts[0]))
                val parent = (metadata["parents"] as JsonArray).items.single() as JsonString
                json(fileJson(drive.create(parent.value, metadata.string("name")!!, parts[1])))
            }

            request.method == "PATCH" && segments.take(3) == listOf("upload", "drive", "v3") -> {
                check(url.queryParameter("uploadType") == "media")
                json(fileJson(drive.update(segments[4], request.body!!.toByteArray())))
            }

            request.method == "PATCH" && segments.size == 4 -> {
                check((parse(body!!)["trashed"] as JsonBool).value)
                drive.trash(segments[3])
                json(obj("id" to JsonString(segments[3])))
            }

            else -> {
                error(400, "badRequest", "not served: ${request.requestLine}")
            }
        }
    }

    /** The two queries Sonic sends: a folder by name, and a folder's files. */
    private suspend fun list(
        query: String,
        pageToken: String?,
    ): MockResponse {
        val folder = Regex("^name = '((?:[^'\\\\]|\\\\.)*)' and mimeType = '[^']+' and trashed = false$")
        val children = Regex("^'([^']+)' in parents and trashed = false$")
        val all =
            folder.matchEntire(query)?.let { match ->
                val name = match.groupValues[1].replace("\\'", "'").replace("\\\\", "\\")
                listOfNotNull(drive.findFolder(name))
            } ?: children.matchEntire(query)?.let { drive.listFiles(it.groupValues[1]) }
                ?: return error(400, "invalidQuery", "unexpected query: $query")
        val start = pageToken?.toInt() ?: 0
        val page = all.drop(start).take(pageSize)
        val members = mutableListOf<Pair<String, JsonValue>>("files" to JsonArray(page.map(::fileJson)))
        if (start + pageSize < all.size) members += "nextPageToken" to JsonString("${start + pageSize}")
        return json(obj(*members.toTypedArray()))
    }

    private fun fileJson(file: DriveFile): JsonObject =
        obj(
            *listOfNotNull(
                "id" to JsonString(file.id),
                "name" to JsonString(file.name),
                file.md5?.let { "md5Checksum" to JsonString(it) },
                file.createdTime?.let { "createdTime" to JsonString(it.toString()) },
                file.modifiedTime?.let { "modifiedTime" to JsonString(it.toString()) },
                "trashed" to JsonBool(file.trashed),
            ).toTypedArray(),
        )

    private fun ok() = MockResponse.Builder().code(200).addHeader("Date", HTTP_DATE.format(serverTime()))

    private fun json(value: JsonObject) =
        ok()
            .addHeader("Content-Type", "application/json; charset=UTF-8")
            .body(CanonicalJson.write(value))
            .build()

    companion object {
        private val HTTP_DATE = DateTimeFormatter.RFC_1123_DATE_TIME.withZone(ZoneOffset.UTC)

        fun obj(vararg members: Pair<String, JsonValue>) = JsonObject(linkedMapOf(*members))

        private fun parse(text: String) = StrictJsonParser.parse(text) as JsonObject

        /** Drive's error shape. */
        fun error(
            code: Int,
            reason: String,
            message: String,
        ): MockResponse =
            MockResponse
                .Builder()
                .code(code)
                .addHeader("Content-Type", "application/json; charset=UTF-8")
                .body(
                    CanonicalJson.write(
                        obj(
                            "error" to
                                obj(
                                    "code" to
                                        io.github.digster.sonic.core.sync.json.JsonNumber
                                            .of(code),
                                    "message" to JsonString(message),
                                    "errors" to JsonArray(listOf(obj("reason" to JsonString(reason)))),
                                ),
                        ),
                    ),
                ).build()
    }
}
