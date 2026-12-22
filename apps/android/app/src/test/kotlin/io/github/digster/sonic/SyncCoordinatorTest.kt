package io.github.digster.sonic

import android.app.PendingIntent
import android.content.Intent
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.SavedRepository
import io.github.digster.sonic.core.data.ShowSettings
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.data.sync.CorrectedClock
import io.github.digster.sonic.core.data.sync.DriveSync
import io.github.digster.sonic.core.data.sync.LocalSyncData
import io.github.digster.sonic.core.data.sync.SyncCache
import io.github.digster.sonic.core.data.sync.SyncIssue
import io.github.digster.sonic.core.drive.DriveException
import io.github.digster.sonic.core.drive.InMemoryDrive
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.sync.Timestamps
import io.github.digster.sonic.sync.AccessRequest
import io.github.digster.sonic.sync.DriveAccess
import io.github.digster.sonic.sync.SyncCoordinator
import io.github.digster.sonic.sync.SyncCoordinator.Outcome
import io.github.digster.sonic.sync.SyncCoordinator.Trigger
import io.github.digster.sonic.sync.SyncProblem
import io.github.digster.sonic.sync.SyncStatus
import io.github.digster.sonic.sync.SyncStore
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.time.Instant
import java.time.temporal.ChronoUnit
import java.util.concurrent.atomic.AtomicInteger

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class SyncCoordinatorTest {
    @get:Rule
    val temp = TemporaryFolder()

    private val context = RuntimeEnvironment.getApplication()
    private val drive = InMemoryDrive(email = "owner@example.com")
    private val access = FakeAccess()
    private lateinit var work: CoroutineScope
    private lateinit var db: SonicDatabase
    private lateinit var store: SyncStore
    private lateinit var library: LibraryRepository
    private lateinit var sync: SyncCoordinator
    private var scheduled = 0

    /** Runs when the sync clock is read for the nth time from now, once. */
    private var clockAction: Pair<Int, () -> Unit>? = null
    private val refreshed = mutableListOf<String>()

    private val show = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    private val other = "0f6e1c9a-52c4-5d0b-9d4e-3a1b7c2e8f10"

    private class FakeAccess : DriveAccess {
        var request: AccessRequest = AccessRequest.Granted
        var consent: AccessRequest = AccessRequest.Granted

        // Written on the coordinator's IO thread, read on the test's.
        val asked = java.util.concurrent.CopyOnWriteArrayList<String>()

        override suspend fun request(chooseAccount: Boolean) =
            request.also {
                asked += if (chooseAccount) "account" else "access"
            }

        override fun consentResult(data: Intent?) = consent

        override suspend fun forget() {
            asked += "forget"
        }

        override suspend fun token() = "token"

        override suspend fun invalidate(token: String) = Unit
    }

    @Before
    fun setUp() {
        // A new scope each time: a test that plays a second device tears the first one down.
        work = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        db = SonicDatabase.inMemory(context)
        store = SyncStore(PreferenceDataStoreFactory.create { java.io.File(temp.newFolder(), "sync.preferences_pb") })
        val clock =
            CorrectedClock {
                clockAction?.let { (left, action) ->
                    clockAction = if (left > 1) left - 1 to action else null
                    if (left == 1) action()
                }
                System.currentTimeMillis()
            }
        library = LibraryRepository(db, FeedFetcher(), clock)
        val local = LocalSyncData(db)
        val cache = SyncCache(temp.newFolder())
        sync =
            SyncCoordinator(
                engine = DriveSync(local, drive, cache, clock, "sonic-android/0.1.0"),
                drive = drive,
                access = access,
                local = local,
                store = store,
                cache = cache,
                clock = clock,
                scope = work,
                refreshShows = { synchronized(refreshed) { refreshed += it } },
                keepAllShows = library::restampSubscriptions,
                scheduleSync = { scheduled++ },
            )
    }

    @After
    fun tearDown() {
        work.cancel()
        db.close()
    }

    private suspend fun follow(id: String) =
        db.podcasts().upsert(
            PodcastEntity(
                id = id,
                feedUrl = "https://feeds.example.com/$id.xml",
                title = "Show",
                author = null,
                description = null,
                imageUrl = null,
                link = null,
                language = null,
                explicit = null,
                type = null,
                subscribedAt = 1_000,
                changedAt = 1_000,
            ),
        )

    /** Waits for the coordinator's background work to reach [condition]. */
    private suspend fun until(condition: suspend (SyncStatus) -> Boolean): SyncStatus {
        repeat(500) {
            val status = sync.status.first()
            if (condition(status)) return status
            Thread.sleep(10)
        }
        throw AssertionError("timed out; status ${sync.status.first()}")
    }

    /** Connects from an empty folder, as the first device does. */
    private suspend fun connectFirst() {
        assertNull(sync.connect())
        until { it.state.connected && !it.busy }
    }

    private fun folderId() = runBlocking { drive.findFolder("Sonic")!!.id }

    @Test
    fun `connecting creates the Sonic folder and uploads this device's library`() =
        runBlocking<Unit> {
            follow(show)

            connectFirst()

            val state = store.current()
            assertEquals("owner@example.com", state.account)
            assertNotNull(state.lastSyncAt)
            assertNotNull(drive.read(folderId(), "subscriptions.json"))
        }

    @Test
    fun `when Google needs the owner, its screen is returned and connecting goes on after it`() =
        runBlocking<Unit> {
            val screen = PendingIntent.getActivity(context, 0, Intent(), PendingIntent.FLAG_IMMUTABLE)
            access.request = AccessRequest.NeedsConsent(screen)

            assertEquals(screen, sync.connect())
            assertFalse(store.current().connected)

            sync.consentResult(Intent())
            until { it.state.connected }
        }

    @Test
    fun `a refused consent is shown and nothing is stored`() =
        runBlocking<Unit> {
            access.request = AccessRequest.Failed("Sign-in was cancelled.")

            assertNull(sync.connect())

            assertEquals("Sign-in was cancelled.", sync.status.first().connectError)
            assertNull(store.current().folderId)
        }

    @Test
    fun `a device with a library joining a folder with one is asked first, then merges`() =
        runBlocking<Unit> {
            follow(show)
            connectFirst()
            // A second device: a fresh database, cache and store, the same Drive.
            tearDown()
            setUp()
            follow(other)
            SavedRepository(db).save(EpisodeRef(other, "ep"))

            sync.connect()
            val asking = until { it.firstMerge != null }

            assertEquals(1, asking.firstMerge!!.addedHere.shows)
            assertEquals(2, asking.firstMerge.addedToDrive.total) // a show and a saved episode
            assertNull(db.podcasts().get(show)) // nothing yet
            assertFalse(asking.state.connected)

            sync.confirmFirstMerge()
            until { it.state.connected && !it.busy }
            assertNotNull(db.podcasts().get(show))
            assertTrue(refreshed.contains(show))
        }

    @Test
    fun `turning the first merge down leaves both sides as they were`() =
        runBlocking<Unit> {
            follow(show)
            connectFirst()
            tearDown()
            setUp()
            follow(other)
            sync.connect()
            until { it.firstMerge != null }
            val before = drive.read(folderId(), "subscriptions.json")!!.toList()

            sync.cancelFirstMerge()
            until { it.state.folderId == null && it.firstMerge == null }

            assertNull(db.podcasts().get(show))
            assertEquals(before, drive.read(folderId(), "subscriptions.json")!!.toList())
        }

    @Test
    fun `every finished sync is announced, for the player, and a failed one is not`() =
        runBlocking<Unit> {
            val heard = AtomicInteger()
            work.launch(start = CoroutineStart.UNDISPATCHED) { sync.synced.collect { heard.incrementAndGet() } }
            connectFirst()
            until { heard.get() == 1 }

            drive.failNext = DriveException.Unavailable("offline")
            sync.sync(Trigger.MANUAL)
            assertEquals(Outcome.SYNCED, sync.sync(Trigger.MANUAL))
            until { heard.get() == 2 }
        }

    @Test
    fun `without Drive connected, sync does nothing`() =
        runBlocking<Unit> {
            assertEquals(Outcome.NOT_CONNECTED, sync.sync(Trigger.APP_OPEN))
            assertTrue(drive.calls.isEmpty())
        }

    @Test
    fun `a lapsed sign-in pauses sync with a prompt, and a network failure retries later`() =
        runBlocking<Unit> {
            connectFirst()

            drive.failNext = DriveException.SignInRequired()
            assertEquals(Outcome.FAILED, sync.sync(Trigger.MANUAL))
            assertEquals(SyncProblem.SIGN_IN, store.current().problem)

            drive.failNext = DriveException.Unavailable("offline")
            val before = scheduled
            assertEquals(Outcome.RETRY_LATER, sync.sync(Trigger.APP_OPEN))
            assertEquals(SyncProblem.OFFLINE, store.current().problem)
            assertEquals(before + 1, scheduled)

            assertEquals(Outcome.SYNCED, sync.sync(Trigger.MANUAL))
            assertNull(store.current().problem)
        }

    @Test
    fun `a Drive API left off in the Cloud project is named`() =
        runBlocking<Unit> {
            connectFirst()
            drive.failNext = DriveException.Refused(403, "accessNotConfigured", "Drive API has not been used")

            sync.sync(Trigger.MANUAL)

            assertEquals(SyncProblem.API_OFF, store.current().problem)
        }

    @Test
    fun `a folder put in the bin disconnects and says why`() =
        runBlocking<Unit> {
            connectFirst()
            drive.trashById(folderId())

            assertEquals(Outcome.FAILED, sync.sync(Trigger.MANUAL))

            val state = store.current()
            assertNull(state.folderId)
            assertEquals(SyncProblem.FOLDER_GONE, state.problem)
        }

    @Test
    fun `a local write that changes nothing Drive carries costs no request`() =
        runBlocking<Unit> {
            follow(show)
            connectFirst()
            drive.calls.clear()
            db.podcasts().upsert(db.podcasts().get(show)!!.copy(etag = "\"v9\""))

            assertEquals(Outcome.SKIPPED, sync.sync(Trigger.CHANGE))
            assertTrue(drive.calls.isEmpty())

            library.setShowSettings(show, ShowSettings(notifyNewEpisodes = false, autoDownload = null))
            assertEquals(Outcome.SYNCED, sync.sync(Trigger.CHANGE))
        }

    /** This device's progress on an episode, as the player saves it. */
    private suspend fun listenTo(positionSec: Long) =
        ListeningRepository(db).saveProgress(show, "ep", positionSec, 3600, played = false)

    private fun progressOnDrive() = String(drive.read(folderId(), "progress.json")!!)

    @Test
    fun `a change made while a sync uploads is sent by the next one`() =
        runBlocking<Unit> {
            connectFirst()
            listenTo(100)
            // The listener pauses just as the older position is on its way up.
            drive.before("update:progress.json") { listenTo(160) }

            assertEquals(Outcome.SYNCED, sync.sync(Trigger.MANUAL))
            assertTrue(progressOnDrive().contains("\"positionSec\": 100"))

            assertEquals(Outcome.SYNCED, sync.sync(Trigger.CHANGE))
            assertTrue(progressOnDrive().contains("\"positionSec\": 160"))
            assertEquals(Outcome.SKIPPED, sync.sync(Trigger.CHANGE))
        }

    @Test
    fun `a change left for the next sync, because Drive had one too, is sent by it`() =
        runBlocking<Unit> {
            connectFirst()
            listenTo(100)
            Thread.sleep(5)
            val stamp = Timestamps.format(Instant.now().truncatedTo(ChronoUnit.MILLIS))
            drive.write(
                folderId(),
                "progress.json",
                """{"schemaVersion": 1, "updatedAt": "$stamp", "generatedBy": "sonic-mac/1.0",
                   "episodes": [{"podcastId": "$show", "episodeGuid": "ep", "changedAt": "$stamp",
                   "positionSec": 130, "played": false}], "removed": []}""".toByteArray(),
            )
            Thread.sleep(5)
            // The clock is read once per file as it is merged, after this device's side was read:
            // subscriptions, saved, then progress. The player saves at that very moment.
            clockAction = 3 to { runBlocking { listenTo(160) } }

            assertEquals(Outcome.SYNCED, sync.sync(Trigger.MANUAL))
            assertNull(clockAction)
            assertEquals(160L, db.progress().get(show, "ep")?.positionSec)
            assertTrue(progressOnDrive().contains("\"positionSec\": 130"))

            assertEquals(Outcome.SYNCED, sync.sync(Trigger.CHANGE))
            assertTrue(progressOnDrive().contains("\"positionSec\": 160"))
        }

    @Test
    fun `a background sync that finds another running comes back later`() =
        runBlocking<Unit> {
            connectFirst()
            val release = CompletableDeferred<Unit>()
            drive.before("list") { release.await() }
            val first = work.async { sync.sync(Trigger.MANUAL) }
            until { it.busy }
            listenTo(100)

            assertEquals(Outcome.RETRY_LATER, sync.sync(Trigger.CHANGE))
            assertEquals(Outcome.SKIPPED, sync.sync(Trigger.APP_OPEN)) // the one running covers it

            release.complete(Unit)
            assertEquals(Outcome.SYNCED, first.await())
        }

    /** Drive's list as another device leaves it after unfollowing [show] an hour ago. */
    private fun unfollowedElsewhere() {
        val stamp = Timestamps.format(Instant.now().minusSeconds(3600).truncatedTo(ChronoUnit.MILLIS))
        drive.write(
            folderId(),
            "subscriptions.json",
            """{"schemaVersion": 1, "updatedAt": "$stamp", "generatedBy": "sonic-mac/1.0", "podcasts": [],
               "removed": [{"id": "$show", "removedAt": "$stamp"}]}""".toByteArray(),
        )
    }

    @Test
    fun `keeping my shows when Drive's list would empty the library puts them back`() =
        runBlocking<Unit> {
            follow(show)
            connectFirst()
            unfollowedElsewhere()
            sync.sync(Trigger.MANUAL)
            val issue = store.current().issues.single()
            assertEquals(SyncIssue.EmptyLibrary(1), issue)

            sync.resolve(issue, accept = false)
            until { status -> status.state.issues.isEmpty() && !status.busy }

            assertNotNull(db.podcasts().get(show))
            assertTrue(String(drive.read(folderId(), "subscriptions.json")!!).contains("\"podcasts\": [\n    {"))
        }

    @Test
    fun `accepting an empty list unfollows here`() =
        runBlocking<Unit> {
            follow(show)
            connectFirst()
            unfollowedElsewhere()
            sync.sync(Trigger.MANUAL)

            sync.resolve(store.current().issues.single(), accept = true)
            until { status -> status.state.issues.isEmpty() && !status.busy }

            assertNull(db.podcasts().get(show))
        }

    @Test
    fun `turning sync off and on again does not ask when neither side would gain anything`() =
        runBlocking<Unit> {
            follow(show)
            connectFirst()
            sync.disconnect()
            until { it.state.folderId == null }

            assertNull(sync.connect())
            val status = until { it.state.connected && !it.busy }

            assertNull(status.firstMerge)
        }

    @Test
    fun `disconnecting forgets the folder, keeps the library and leaves Google's permission alone`() =
        runBlocking<Unit> {
            follow(show)
            connectFirst()

            sync.disconnect()
            // The folder is forgotten first and the sign-in after it, so wait for both.
            until { it.state.folderId == null && "forget" in access.asked }

            assertNotNull(db.podcasts().get(show))
            assertNotNull(drive.read(folderId(), "subscriptions.json"))
            assertEquals(Outcome.NOT_CONNECTED, sync.sync(Trigger.MANUAL))
        }

    @Test
    fun `turning sync on and signing in again ask for the account, finishing a connect does not`() =
        runBlocking<Unit> {
            drive.failNext = DriveException.Unavailable("lost") // after the consent: connecting is cut short
            assertNull(sync.connect())
            until { it.connectError != null }
            drive.before("list") { throw DriveException.Unavailable("lost") }
            assertNull(sync.connect()) // the folder is known now, the first merge has not run
            until { it.unfinished && it.connectError != null }
            connectFirst()
            assertEquals(listOf("account", "account", "access"), access.asked.toList())

            // Google still remembers the last account, which may not be the one wanted now.
            drive.failNext = DriveException.SignInRequired()
            sync.sync(Trigger.MANUAL)
            connectFirst()
            assertEquals("account", access.asked.last())
        }

    @Test
    fun `signing in again to the same folder does not ask about a first merge`() =
        runBlocking<Unit> {
            follow(show)
            connectFirst()
            drive.write(
                folderId(),
                "saved.json",
                """{"schemaVersion": 1, "updatedAt": "2026-01-01T00:00:00.000Z", "generatedBy": "sonic-mac/1.0",
                   "episodes": [{"podcastId": "$show", "episodeGuid": "x", "changedAt": "2026-01-01T00:00:00.000Z"}],
                   "removed": []}""".toByteArray(),
            )

            sync.connect()
            until { it.state.lastSyncAt != null && !it.busy && db.saved().get(show, "x") != null }

            assertNull(sync.status.first().firstMerge)
        }

    @Test
    fun `issues survive in the store`() {
        val issues =
            listOf(
                SyncIssue.Newer("playlists.json"),
                SyncIssue.Unreadable("saved.json", "not JSON"),
                SyncIssue.EmptyLibrary(3),
                SyncIssue.CannotWrite("progress.json", "bad"),
            )
        assertEquals(issues, SyncStore.decodeIssues(SyncStore.encodeIssues(issues)))
        assertEquals(emptyList<SyncIssue>(), SyncStore.decodeIssues("not json"))
    }
}
