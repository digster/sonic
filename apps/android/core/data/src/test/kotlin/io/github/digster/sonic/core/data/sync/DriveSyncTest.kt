package io.github.digster.sonic.core.data.sync

import io.github.digster.sonic.core.data.BookmarkRepository
import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.PlaylistRepository
import io.github.digster.sonic.core.data.SavedRepository
import io.github.digster.sonic.core.data.ShowSettings
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.drive.InMemoryDrive
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.sync.Kind
import io.github.digster.sonic.core.sync.MergeMode
import io.github.digster.sonic.core.sync.Outcome
import io.github.digster.sonic.core.sync.Timestamps
import io.github.digster.sonic.core.sync.Validator
import io.github.digster.sonic.core.sync.json.JsonArray
import io.github.digster.sonic.core.sync.json.JsonBool
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.JsonString
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.time.Instant

/**
 * Two devices and one Drive: each [Device] has its own database, cache and
 * clock, and both sync with the same [InMemoryDrive], as the phone and the
 * Mac will.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class DriveSyncTest {
    @get:Rule
    val temp = TemporaryFolder()

    private val drive = InMemoryDrive()
    private lateinit var folder: String
    private lateinit var a: Device
    private lateinit var b: Device

    private val show = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    private val other = "0f6e1c9a-52c4-5d0b-9d4e-3a1b7c2e8f10"
    private val episode = EpisodeRef(show, "ep-1")

    // 2026-12-18T18:03:00Z
    private val t0 = Instant.parse("2026-12-18T18:03:00Z").toEpochMilli()

    inner class Device(
        name: String,
    ) {
        var now = t0
        val clock = Clock { now }
        val db: SonicDatabase = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
        val cache = SyncCache(temp.newFolder(name))
        val local = LocalSyncData(db)
        val sync = DriveSync(local, drive, cache, clock, "sonic-android/0.1.0")
        val library = LibraryRepository(db, FeedFetcher(), clock)
        val saved = SavedRepository(db, clock)
        val listening = ListeningRepository(db, clock)
        val playlists = PlaylistRepository(db, clock)
        val bookmarks = BookmarkRepository(db, clock)

        suspend fun follow(
            id: String,
            title: String = "Show $id",
        ) = db.podcasts().upsert(
            PodcastEntity(
                id = id,
                feedUrl = "https://feeds.example.com/$id.xml",
                title = title,
                author = null,
                description = null,
                imageUrl = null,
                link = null,
                language = null,
                explicit = null,
                type = null,
                subscribedAt = now,
                changedAt = now,
            ),
        )

        suspend fun run(
            mode: MergeMode = MergeMode.SYNC,
            approvals: Set<Approval> = emptySet(),
        ) = sync.sync(folder, mode, approvals)
    }

    @Before
    fun setUp() =
        runTest {
            folder = drive.createFolder("Sonic").id
            a = Device("a")
            b = Device("b")
        }

    @After
    fun tearDown() {
        a.db.close()
        b.db.close()
    }

    private fun driveFile(name: String): JsonObject? =
        drive.read(folder, name)?.let { StrictJsonParser.parse(it) as JsonObject }

    private fun ids(
        name: String,
        array: String,
    ) = driveFile(name)!!.array(array)!!.map { (it as JsonObject).string("id") }

    @Test
    fun `the first device to connect uploads everything it has, as valid canonical files`() =
        runTest {
            a.follow(show)
            a.saved.save(episode)
            a.listening.saveProgress(show, "ep-1", 120, 3600, played = false)
            a.listening.recordListening(show, "ep-1", t0, 120, completed = false)
            a.playlists.add(a.playlists.create("Road trip"), episode)

            val report = a.run(MergeMode.FIRST_CONNECT)

            assertEquals(
                setOf(
                    "subscriptions.json",
                    "saved.json",
                    "progress.json",
                    "playlists.json",
                    "bookmarks.json",
                    "digests.json",
                    "history-2026.json",
                ),
                report.uploaded.toSet(),
            )
            assertTrue(report.deviceHadData)
            assertFalse(report.driveHadData)
            for (name in report.uploaded) {
                val kind = Kind.fromFileName(name)!!
                val year = if (kind == Kind.HISTORY) 2026 else null
                val result = Validator.validate(kind, drive.read(folder, name)!!, year, checkCanonical = true)
                assertEquals(name, Outcome.VALID, result.outcome)
                assertEquals(name, true, result.canonical)
                assertEquals("sonic-android/0.1.0", result.document!!.string("generatedBy"))
            }
            assertEquals(listOf(show), ids("subscriptions.json", "podcasts"))
        }

    @Test
    fun `a second device with nothing takes Drive's library, and refreshes the new shows`() =
        runTest {
            a.follow(show, title = "Harbour Lights")
            a.saved.save(episode)
            a.listening.saveProgress(show, "ep-1", 120, 3600, played = false)
            a.listening.recordListening(show, "ep-1", t0, 120, completed = false)
            a.run(MergeMode.FIRST_CONNECT)

            val preview = b.sync.preview(folder)
            assertFalse(preview.deviceHadData)
            assertTrue(preview.driveHadData)
            assertEquals(1, preview.addedHere.shows)
            assertNull(b.db.podcasts().get(show)) // a preview changes nothing

            val report = b.run(MergeMode.FIRST_CONNECT)

            assertEquals(listOf(show), report.toRefresh)
            assertEquals(
                "Harbour Lights",
                b.db
                    .podcasts()
                    .get(show)
                    ?.title,
            )
            assertNotNull(b.db.saved().get(show, "ep-1"))
            assertEquals(
                120L,
                b.db
                    .progress()
                    .get(show, "ep-1")
                    ?.positionSec,
            )
            assertEquals(
                1,
                b.db
                    .history()
                    .between(0, Long.MAX_VALUE)
                    .size,
            )
            assertTrue(report.uploaded.isEmpty()) // Drive already had all of it
        }

    @Test
    fun `files nobody changed are neither downloaded nor uploaded again`() =
        runTest {
            a.follow(show)
            a.run(MergeMode.FIRST_CONNECT)
            b.run(MergeMode.FIRST_CONNECT)
            drive.calls.clear()

            b.run()

            assertEquals(listOf("file", "list"), drive.calls)
        }

    @Test
    fun `changes on both devices meet, and a removal reaches the other device`() =
        runTest {
            a.follow(show)
            a.follow(other)
            a.run(MergeMode.FIRST_CONNECT)
            b.run(MergeMode.FIRST_CONNECT)
            b.listening.saveProgress(show, "ep-1", 300, null, played = false)

            a.now += 60_000
            a.library.unsubscribe(show)
            b.now += 120_000
            b.saved.save(EpisodeRef(other, "ep-9"))
            a.run()
            b.run()
            a.run()

            for (device in listOf(a, b)) {
                assertNull(device.db.podcasts().get(show))
                assertNotNull(device.db.podcasts().get(other))
                assertNotNull(device.db.saved().get(other, "ep-9"))
                assertNotNull(device.db.removals().get("subscriptions", show))
            }
            // Unfollowing keeps what was listened to.
            assertEquals(
                300L,
                b.db
                    .progress()
                    .get(show, "ep-1")
                    ?.positionSec,
            )
            assertEquals(a.local.fingerprint(), b.local.fingerprint())
        }

    @Test
    fun `fields this version does not know survive a round trip, at every level`() =
        runTest {
            val stamp = Timestamps.format(Instant.ofEpochMilli(t0))
            drive.write(
                folder,
                "subscriptions.json",
                """
                {"schemaVersion": 1, "updatedAt": "$stamp", "generatedBy": "sonic-mac/2.0", "futureTop": [3, 1],
                 "podcasts": [{"id": "$show", "feedUrl": "https://feeds.example.com/s.xml", "changedAt": "$stamp",
                   "subscribedAt": "$stamp", "futureRecord": {"x": 1},
                   "settings": {"playbackSpeed": 1.5, "futureSetting": true}, "ids": {"futureId": "z"}}],
                 "removed": []}
                """.trimIndent().toByteArray(),
            )
            b.run()
            assertEquals(
                1.5,
                b.db
                    .podcasts()
                    .get(show)
                    ?.playbackSpeed,
            )

            b.now += 1_000
            b.library.setShowSettings(
                show,
                ShowSettings(notifyNewEpisodes = false, autoDownload = "all", skipChapters = listOf("Sponsors", "Ads")),
            )
            b.run()

            val file = driveFile("subscriptions.json")!!
            val record = file.array("podcasts")!!.single() as JsonObject
            val settings = record["settings"] as JsonObject
            assertEquals("all", settings.string("autoDownload"))
            val rules = settings["skipChapters"] as JsonArray
            assertEquals(listOf("Sponsors", "Ads"), rules.items.map { (it as JsonString).value })
            assertEquals(JsonBool(true), settings["futureSetting"])
            assertNotNull(record["futureRecord"])
            assertEquals("z", (record["ids"] as JsonObject).string("futureId"))
            assertNotNull(file["futureTop"])
        }

    @Test
    fun `a file from a newer Sonic is neither applied nor overwritten, and the rest still syncs`() =
        runTest {
            a.follow(show)
            a.saved.save(episode)
            val newer = """{"schemaVersion": 2, "podcasts": "a new shape"}""".toByteArray()
            drive.write(folder, "subscriptions.json", newer)

            val report = a.run()

            assertEquals(listOf(SyncIssue.Newer("subscriptions.json")), report.issues)
            assertArrayEquals(newer, drive.read(folder, "subscriptions.json"))
            assertNotNull(driveFile("saved.json"))
        }

    @Test
    fun `an unreadable file waits for the owner, then is replaced in place`() =
        runTest {
            a.saved.save(episode)
            val broken = drive.write(folder, "saved.json", "{\"schemaVersion\": 1, ".toByteArray())

            val report = a.run()
            assertTrue(report.issues.single() is SyncIssue.Unreadable)
            assertEquals(broken.md5, InMemoryDrive.md5(drive.read(folder, "saved.json")!!))

            a.run(approvals = setOf(Approval.ReplaceUnreadable("saved.json")))

            assertEquals(listOf("saved.json"), drive.names(folder).filter { it == "saved.json" })
            val episodes = driveFile("saved.json")!!.array("episodes")!!
            assertEquals("ep-1", (episodes.single() as JsonObject).string("episodeGuid"))
        }

    @Test
    fun `a list that would unfollow everything waits for the owner`() =
        runTest {
            a.follow(show)
            a.follow(other)
            a.run(MergeMode.FIRST_CONNECT)
            b.run(MergeMode.FIRST_CONNECT)
            b.now += 60_000
            b.library.unsubscribe(show)
            b.library.unsubscribe(other)
            b.run()

            a.now += 120_000
            val report = a.run()

            assertEquals(listOf(SyncIssue.EmptyLibrary(showsHere = 2)), report.issues)
            assertEquals(
                2,
                a.db
                    .podcasts()
                    .all()
                    .size,
            )

            a.run(approvals = setOf(Approval.EmptyLibrary))
            assertTrue(
                a.db
                    .podcasts()
                    .all()
                    .isEmpty(),
            )
        }

    @Test
    fun `the first connect removes nothing, and restamps what it keeps`() =
        runTest {
            a.follow(show)
            a.run(MergeMode.FIRST_CONNECT)
            a.now += 60_000
            a.library.unsubscribe(show)
            a.run()
            b.now = a.now - 30_000 // followed before the removal
            b.follow(show)
            b.now = a.now + 5_000

            b.run(MergeMode.FIRST_CONNECT)

            assertEquals(
                b.now,
                b.db
                    .podcasts()
                    .get(show)
                    ?.changedAt,
            )
            assertEquals(listOf(show), ids("subscriptions.json", "podcasts"))
        }

    @Test
    fun `copies two devices created at once are merged and the extra one put in the bin`() =
        runTest {
            val stamp = Timestamps.format(Instant.ofEpochMilli(t0))

            fun savedFile(guid: String) =
                """{"schemaVersion": 1, "updatedAt": "$stamp", "generatedBy": "sonic-mac/1.0",
                   "episodes": [{"podcastId": "$show", "episodeGuid": "$guid", "changedAt": "$stamp"}],
                   "removed": []}""".toByteArray()
            drive.write(folder, "saved.json", savedFile("one"))
            drive.addDuplicate(folder, "saved.json", savedFile("two"))

            a.run()

            assertNotNull(a.db.saved().get(show, "one"))
            assertNotNull(a.db.saved().get(show, "two"))
            assertTrue(drive.calls.contains("trash:saved.json"))
            val guids = driveFile("saved.json")!!.array("episodes")!!.map { (it as JsonObject).string("episodeGuid") }
            assertEquals(listOf("one", "two"), guids)
        }

    @Test
    fun `a show moved on another device takes its new address and is read again`() =
        runTest {
            a.follow(show)
            a.run(MergeMode.FIRST_CONNECT)
            b.run(MergeMode.FIRST_CONNECT)
            val mine = b.db.podcasts().get(show)!!
            b.db.podcasts().upsert(mine.copy(etag = "\"v1\"", title = "Local title"))

            a.now += 60_000
            a.db.podcasts().upsert(
                a.db
                    .podcasts()
                    .get(show)!!
                    .copy(feedUrl = "https://new.example.com/feed", changedAt = a.now, title = "Theirs"),
            )
            a.run()
            val report = b.run()

            val moved = b.db.podcasts().get(show)!!
            assertEquals("https://new.example.com/feed", moved.feedUrl)
            assertNull(moved.etag)
            assertEquals("Local title", moved.title) // this device's copy from the feed wins over the record's
            assertEquals(listOf(show), report.toRefresh)
        }

    @Test
    fun `history files are per year and merge as a union`() =
        runTest {
            val lastYear = Instant.parse("2025-06-01T10:00:00Z").toEpochMilli()
            a.listening.recordListening(show, "old", lastYear, 60, completed = true)
            a.listening.recordListening(show, "ep-1", t0, 60, completed = false)
            b.listening.recordListening(show, "ep-2", t0 + 1_000, 30, completed = false)

            a.run()
            b.run()
            a.run()

            assertEquals(1, driveFile("history-2025.json")!!.array("entries")!!.size)
            assertEquals(2, driveFile("history-2026.json")!!.array("entries")!!.size)
            assertEquals(
                3,
                a.db
                    .history()
                    .between(0, Long.MAX_VALUE)
                    .size,
            )
            assertEquals(
                3,
                b.db
                    .history()
                    .between(0, Long.MAX_VALUE)
                    .size,
            )
        }

    @Test
    fun `a record this device could not write validly is reported, not uploaded`() =
        runTest {
            a.follow(show)
            a.db.podcasts().upsert(
                a.db
                    .podcasts()
                    .get(show)!!
                    .copy(folder = ""),
            )

            val report = a.run()

            assertTrue(report.issues.single() is SyncIssue.CannotWrite)
            assertNull(drive.read(folder, "subscriptions.json"))
        }

    @Test
    fun `a folder put in the bin stops sync`() =
        runTest {
            drive.trashById(folder)
            try {
                a.run()
                fail("expected the folder to be reported gone")
            } catch (_: SyncFolderGoneException) {
                // expected
            }
        }

    @Test
    fun `a change made here while syncing is kept for the next sync`() =
        runTest {
            a.listening.saveProgress(show, "ep-1", 100, null, played = false)
            val snapshot = a.local.snapshot(Kind.PROGRESS)
            // Drive's newer copy says 500…
            val merged =
                StrictJsonParser.parse(
                    """{"schemaVersion": 1, "episodes": [{"podcastId": "$show", "episodeGuid": "ep-1",
                       "changedAt": "2030-01-01T00:00:00.000Z", "positionSec": 500, "played": false}],
                       "removed": []}""",
                ) as JsonObject
            // …but the player moves on before the merge is written.
            a.now += 1_000
            a.listening.saveProgress(show, "ep-1", 160, null, played = false)

            val applied = a.local.apply(snapshot, merged)

            assertEquals(1, applied.skipped)
            assertEquals(
                160L,
                a.db
                    .progress()
                    .get(show, "ep-1")
                    ?.positionSec,
            )
        }

    @Test
    fun `a sync's fingerprint is what this device holds after it, whatever the sync did`() =
        runTest {
            suspend fun check(
                device: Device,
                what: String,
                report: SyncReport,
            ) = assertEquals(what, device.local.fingerprint(), report.fingerprint)

            check(a, "nothing on either side", a.run(MergeMode.FIRST_CONNECT))
            a.follow(show)
            a.saved.save(episode)
            a.listening.saveProgress(show, "ep-1", 120, 3600, played = false)
            a.listening.recordListening(show, "ep-1", t0, 120, completed = false)
            a.playlists.add(a.playlists.create("Road trip"), episode)
            check(a, "uploading", a.run())
            check(b, "taking everything", b.run(MergeMode.FIRST_CONNECT))
            check(b, "nothing new", b.run())

            b.now += 60_000
            b.library.unsubscribe(show)
            b.saved.unsave(episode)
            b.listening.recordListening(show, "old", Instant.parse("2025-06-01T10:00:00Z").toEpochMilli(), 60, true)
            b.follow(other, title = "Their title")
            check(b, "removals and another year", b.run())
            a.now += 120_000
            a.follow(other, title = "Local title") // kept here over the record's
            check(a, "a merge of both", a.run())

            drive.write(folder, "saved.json", "{".toByteArray())
            drive.write(folder, "playlists.json", """{"schemaVersion": 2}""".toByteArray())
            check(a, "files left alone", a.run())
            assertNull(a.sync.preview(folder).fingerprint)
        }

    @Test
    fun `the fingerprint moves with synced data, not with a feed's bookkeeping`() =
        runTest {
            a.follow(show)
            val before = a.local.fingerprint()
            a.db.podcasts().upsert(
                a.db
                    .podcasts()
                    .get(show)!!
                    .copy(etag = "\"v2\"", lastRefreshAt = 5),
            )
            assertEquals(before, a.local.fingerprint())

            a.saved.save(episode)
            assertFalse(before == a.local.fingerprint())
        }

    @Test
    fun `a bookmark, its note and its removal reach the other device`() =
        runTest {
            val id = a.bookmarks.add(episode, 754, "Wire")
            a.run(MergeMode.FIRST_CONNECT)
            val report = b.run(MergeMode.FIRST_CONNECT)
            assertEquals(1, report.addedHere.bookmarks)
            assertEquals(a.db.bookmarks().get(id), b.db.bookmarks().get(id))

            b.now += 1_000
            b.bookmarks.setNote(id, "Bent wire")
            b.run()
            a.run()
            assertEquals(
                "Bent wire",
                a.db
                    .bookmarks()
                    .get(id)!!
                    .note,
            )

            a.now += 2_000
            a.bookmarks.remove(id)
            a.run()
            b.run()
            assertNull(b.db.bookmarks().get(id))
            assertEquals(listOf(id), ids("bookmarks.json", "removed"))
        }

    @Test
    fun `what a newer Sonic wrote about a bookmark survives an edit here`() =
        runTest {
            val id = a.bookmarks.add(episode, 754)
            a.run(MergeMode.FIRST_CONNECT)
            val record = driveFile("bookmarks.json")!!.array("bookmarks")!!.single() as JsonObject
            val newer = SyncRecords.toBookmark(record.with("colour", JsonBool(true)))
            a.db.bookmarks().upsert(newer)
            a.now += 1_000
            a.bookmarks.setNote(id, "Wire")
            a.run()
            val written = driveFile("bookmarks.json")!!.array("bookmarks")!!.single() as JsonObject
            assertEquals(JsonBool(true), written["colour"])
            assertEquals("Wire", written.string("note"))
        }

    @Test
    fun `every kind of change that Drive carries is heard of`() =
        runBlocking<Unit> {
            a.follow(show)
            val changes =
                mapOf<String, suspend () -> Unit>(
                    "podcasts" to { a.library.moveToFolder(listOf(show), "News") },
                    "saved" to { a.saved.save(episode) },
                    "progress" to { a.listening.saveProgress(show, "ep-1", 120, 3600, played = false) },
                    "playlists" to { a.playlists.create("Road trip") },
                    "bookmarks" to { a.bookmarks.add(episode, 754) },
                    "history" to { a.listening.recordListening(show, "ep-1", t0, 120, completed = false) },
                )
            for ((table, change) in changes) {
                val heard =
                    async(Dispatchers.IO) { withTimeoutOrNull(5_000) { a.local.changes().first { table in it } } }
                // The flow listens from when it is collected: the change is made again until it is heard.
                while (heard.isActive) {
                    change()
                    a.now += 1_000
                    if (table == "podcasts") a.library.moveToFolder(listOf(show), null)
                    if (table == "saved") a.saved.unsave(episode)
                    if (table == "progress") a.listening.saveProgress(show, "ep-1", a.now, 3600, played = false)
                    delay(20)
                }
                assertNotNull(table, heard.await())
            }
        }
}
