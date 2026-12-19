package io.github.digster.sonic.core.drive

import kotlinx.coroutines.test.runTest
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import java.time.Instant

class DriveRestClientTest {
    private val fake = FakeDriveServer()
    private val server = MockWebServer()
    private val tokens = FakeTokens()
    private lateinit var client: DriveRestClient

    /** Hands out tokens in order (the last one repeats) and remembers which were dropped. */
    private class FakeTokens(
        var queue: MutableList<String> = mutableListOf("good"),
    ) : AccessTokens {
        val invalidated = mutableListOf<String>()

        override suspend fun token(): String = if (queue.size > 1) queue.removeAt(0) else queue.single()

        override suspend fun invalidate(token: String) {
            invalidated += token
        }
    }

    @Before
    fun start() {
        server.dispatcher = fake
        server.start()
        client = DriveRestClient(tokens, baseUrl = server.url("/"))
    }

    @After
    fun stop() {
        server.close()
    }

    private suspend inline fun <reified T : DriveException> assertFails(block: () -> Unit): T {
        try {
            block()
        } catch (error: DriveException) {
            assertTrue("expected ${T::class.simpleName}, got $error", error is T)
            return error as T
        }
        fail("expected ${T::class.simpleName}")
        throw AssertionError()
    }

    @Test
    fun `a created folder is found by name, and quotes in a name are escaped`() =
        runTest {
            assertNull(client.findFolder("Sonic"))
            val created = client.createFolder("Sonic")
            val odd = client.createFolder("It's \\ odd")

            assertEquals(created, client.findFolder("Sonic"))
            assertEquals(odd.id, client.findFolder("It's \\ odd")?.id)
        }

    @Test
    fun `the oldest of two folders with the name wins`() =
        runTest {
            val first = client.createFolder("Sonic")
            client.createFolder("Sonic")

            assertEquals(first.id, client.findFolder("Sonic")?.id)
        }

    @Test
    fun `a file is created in the folder in one multipart request, then read back`() =
        runTest {
            val folder = client.createFolder("Sonic")
            val content = "{\"schemaVersion\": 1}\n".toByteArray()

            val file = client.create(folder.id, "subscriptions.json", content)

            assertEquals("subscriptions.json", file.name)
            assertEquals(InMemoryDrive.md5(content), file.md5)
            assertArrayEquals(content, fake.drive.read(folder.id, "subscriptions.json"))
            assertArrayEquals(content, client.download(file.id))
            val upload = fake.requests.last { it.method == "POST" }
            assertTrue(upload.headers["Content-Type"]!!.startsWith("multipart/related"))
            assertEquals(DriveRestClient.USER_AGENT, upload.headers["User-Agent"])
        }

    @Test
    fun `an update replaces the content and its checksum`() =
        runTest {
            val folder = client.createFolder("Sonic")
            val file = client.create(folder.id, "saved.json", "a".toByteArray())

            val updated = client.update(file.id, "b".toByteArray())

            assertEquals(file.id, updated.id)
            assertNotEquals(file.md5, updated.md5)
            assertArrayEquals("b".toByteArray(), client.download(file.id))
        }

    @Test
    fun `a listing follows every page and leaves out the bin`() =
        runTest {
            val folder = client.createFolder("Sonic")
            val names = (1..5).map { "history-202$it.json" }
            names.forEach { client.create(folder.id, it, "{}".toByteArray()) }
            val binned = client.create(folder.id, "old.json", "{}".toByteArray())
            client.trash(binned.id)

            val listed = client.listFiles(folder.id)

            assertEquals(names, listed.map { it.name })
            assertTrue(client.file(binned.id).trashed)
            assertTrue(fake.requests.count { it.url.queryParameter("pageToken") != null } >= 2)
        }

    @Test
    fun `a refused token is dropped and the request repeated with a fresh one`() =
        runTest {
            tokens.queue = mutableListOf("stale", "good")

            client.createFolder("Sonic")

            assertEquals(listOf("stale"), tokens.invalidated)
            assertEquals(1, fake.drive.calls.count { it == "createFolder" })
        }

    @Test
    fun `a fresh token refused as well asks for sign-in`() =
        runTest {
            fake.validToken = "never"

            assertFails<DriveException.SignInRequired> { client.findFolder("Sonic") }
            assertEquals(2, tokens.invalidated.size)
        }

    @Test
    fun `rate limits are retryable, with Retry-After when Drive gives one`() =
        runTest {
            fake.queued += FakeDriveServer.error(403, "userRateLimitExceeded", "slow down")
            val limited = assertFails<DriveException.RateLimited> { client.findFolder("Sonic") }
            assertTrue(limited.retryable)

            fake.queued +=
                MockResponse
                    .Builder()
                    .code(429)
                    .addHeader("Retry-After", "30")
                    .build()
            assertEquals(30L, assertFails<DriveException.RateLimited> { client.findFolder("Sonic") }.retryAfterSeconds)
        }

    @Test
    fun `a Cloud project without the Drive API is refused, not retried`() =
        runTest {
            fake.queued += FakeDriveServer.error(403, "accessNotConfigured", "Drive API has not been used")

            val refused = assertFails<DriveException.Refused> { client.findFolder("Sonic") }

            assertEquals("accessNotConfigured", refused.reason)
            assertFalse(refused.retryable)
        }

    @Test
    fun `a missing scope asks for sign-in`() =
        runTest {
            fake.queued += FakeDriveServer.error(403, "insufficientPermissions", "Insufficient Permission")

            assertFails<DriveException.SignInRequired> { client.findFolder("Sonic") }
        }

    @Test
    fun `server errors and a lost network are retryable`() =
        runTest {
            fake.queued += MockResponse.Builder().code(503).build()
            assertTrue(assertFails<DriveException.Unavailable> { client.findFolder("Sonic") }.retryable)

            server.close()
            assertTrue(assertFails<DriveException.Unavailable> { client.findFolder("Sonic") }.retryable)
        }

    @Test
    fun `a file that is gone is NotFound`() =
        runTest {
            assertFails<DriveException.NotFound> { client.file("missing") }
        }

    @Test
    fun `a download larger than the cap is refused`() =
        runTest {
            val small = DriveRestClient(tokens, baseUrl = server.url("/"), maxFileBytes = 4)
            val folder = client.createFolder("Sonic")
            val file = client.create(folder.id, "progress.json", "0123456789".toByteArray())

            assertFails<DriveException.Malformed> { small.download(file.id) }
        }

    @Test
    fun `an answer that is not JSON is Malformed`() =
        runTest {
            fake.queued +=
                MockResponse
                    .Builder()
                    .code(200)
                    .body("<html>")
                    .build()

            assertFails<DriveException.Malformed> { client.findFolder("Sonic") }
        }

    @Test
    fun `Google's clock offset comes from the Date header`() =
        runTest {
            assertNull(client.serverClockOffsetMillis())
            fake.serverTime = { Instant.now().plusSeconds(3600) }

            client.findFolder("Sonic")

            val offset = client.serverClockOffsetMillis()!!
            assertTrue("offset $offset", offset in 3_598_000..3_602_000)
        }

    @Test
    fun `the account's address comes from about`() =
        runTest {
            assertEquals("owner@example.com", client.accountEmail())
        }
}
