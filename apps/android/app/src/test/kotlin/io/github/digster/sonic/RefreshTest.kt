package io.github.digster.sonic

import android.app.Application
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.test.core.app.ApplicationProvider
import androidx.work.Configuration
import androidx.work.ListenableWorker
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.testing.SynchronousExecutor
import androidx.work.testing.TestListenableWorkerBuilder
import androidx.work.testing.WorkManagerTestInitHelper
import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.NewEpisodes
import io.github.digster.sonic.core.data.RefreshResult
import io.github.digster.sonic.core.data.SubscribeResult
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.refresh.RefreshScheduler
import io.github.digster.sonic.refresh.RefreshWorker
import io.github.digster.sonic.refresh.Refresher
import io.github.digster.sonic.settings.SettingsRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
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
import org.robolectric.annotation.Config
import java.time.Instant
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** An application that hands the refresh job a test refresher. */
class RefreshTestApp :
    Application(),
    Refresher.Provider {
    override lateinit var refresher: Refresher
}

/** The refresh coordinator, its background job and its schedule, against a local feed server. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = RefreshTestApp::class)
class RefreshTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val app: RefreshTestApp = ApplicationProvider.getApplicationContext()
    private lateinit var server: MockWebServer
    private lateinit var db: SonicDatabase
    private lateinit var library: LibraryRepository
    private lateinit var settings: SettingsRepository
    private lateinit var refresher: Refresher

    private var now = Instant.parse("2026-12-19T12:00:00Z").toEpochMilli()

    @Volatile private var feed = feed("old" to "Mon, 01 Jan 2024 08:00:00 GMT")

    /** Holds feed replies back while set, to catch a check in the middle. */
    @Volatile private var gate: CountDownLatch? = null
    private val afterRefresh = mutableListOf<List<RefreshResult>>()
    private val syncedBefore = mutableListOf<Refresher.Trigger>()
    private val notified = mutableListOf<Pair<List<NewEpisodes>, Boolean>>()

    private fun feed(vararg items: Pair<String, String>) =
        """<?xml version="1.0"?><rss version="2.0"><channel><title>Harbour Lights</title>""" +
            items.joinToString("") { (guid, date) ->
                "<item><guid>$guid</guid><title>Episode $guid</title><pubDate>$date</pubDate>" +
                    "<enclosure url=\"https://media.example.com/$guid.mp3\" type=\"audio/mpeg\" length=\"1\"/></item>"
            } + "</channel></rss>"

    @Before
    fun setUp() =
        runBlocking {
            server =
                MockWebServer().apply {
                    dispatcher =
                        object : Dispatcher() {
                            override fun dispatch(request: RecordedRequest): MockResponse {
                                gate?.await(5, TimeUnit.SECONDS)
                                return MockResponse.Builder().body(feed).build()
                            }
                        }
                    start()
                }
            db = SonicDatabase.inMemory(app)
            library = LibraryRepository(db, FeedFetcher(OkHttpClient()), Clock { now })
            settings =
                SettingsRepository(PreferenceDataStoreFactory.create { folder.newFile("settings.preferences_pb") })
            refresher =
                Refresher(
                    library,
                    settings,
                    afterRefresh = { synchronized(afterRefresh) { afterRefresh += it } },
                    notify = { found, byDefault -> synchronized(notified) { notified += found to byDefault } },
                    clock = Clock { now },
                    beforeRefresh = { trigger -> synchronized(syncedBefore) { syncedBefore += trigger } },
                )
            app.refresher = refresher
            library.subscribe(server.url("/feed.xml").toString()) as SubscribeResult.Subscribed
            Unit
        }

    @After
    fun tearDown() {
        gate?.countDown()
        db.close()
        server.close()
    }

    @Test
    fun `a background check notifies about recent new episodes and hands them to downloads`() =
        runBlocking {
            feed =
                feed(
                    "old" to "Mon, 01 Jan 2024 08:00:00 GMT",
                    "fresh" to "Fri, 18 Dec 2026 06:00:00 GMT",
                    "rekeyed" to "Tue, 02 Jan 2024 08:00:00 GMT",
                )
            val found = refresher.refreshAll(Refresher.Trigger.SCHEDULED)!!
            assertEquals(listOf("fresh"), found.single().episodes.map { it.guid })
            assertEquals(listOf("fresh"), afterRefresh.single().single().newGuids)
            assertEquals(true, notified.single().second) // the Settings default, on
            assertEquals(now, settings.lastRefreshAt.first())
        }

    @Test
    fun `every check syncs with Drive first`() =
        runBlocking {
            feed = feed("old" to "Mon, 01 Jan 2024 08:00:00 GMT")
            refresher.refreshAll(Refresher.Trigger.ON_DEMAND)
            refresher.refreshAll(Refresher.Trigger.SCHEDULED)
            assertEquals(listOf(Refresher.Trigger.ON_DEMAND, Refresher.Trigger.SCHEDULED), syncedBefore)
        }

    @Test
    fun `a check the listener asked for does not notify`() =
        runBlocking {
            feed = feed("old" to "Mon, 01 Jan 2024 08:00:00 GMT", "fresh" to "Fri, 18 Dec 2026 06:00:00 GMT")
            refresher.refreshAll(Refresher.Trigger.ON_DEMAND)
            refresher.refreshAll(Refresher.Trigger.APP_OPEN)
            assertTrue(notified.isEmpty())
            assertEquals(2, afterRefresh.size)
        }

    @Test
    fun `one check runs at a time, and screens see it running`() =
        runBlocking {
            gate = CountDownLatch(1)
            val first = async(Dispatchers.IO) { refresher.refreshAll(Refresher.Trigger.SCHEDULED) }
            withTimeout(5_000) { while (!refresher.refreshing.value) delay(10) }
            assertNull(refresher.refreshAll(Refresher.Trigger.ON_DEMAND)) // dropped: the running one covers it
            gate!!.countDown()
            assertNotNull(first.await())
            assertFalse(refresher.refreshing.value)
        }

    @Test
    fun `opening the app checks only when the last check is old`() =
        runBlocking {
            assertNotNull(refresher.refreshIfStale()) // never checked
            now += TimeUnit.MINUTES.toMillis(10)
            assertNull(refresher.refreshIfStale())
            now += Refresher.STALE_AFTER_MILLIS
            assertNotNull(refresher.refreshIfStale())
        }

    @Test
    fun `the background job runs a scheduled check`() =
        runBlocking {
            feed = feed("old" to "Mon, 01 Jan 2024 08:00:00 GMT", "fresh" to "Fri, 18 Dec 2026 06:00:00 GMT")
            val result = TestListenableWorkerBuilder<RefreshWorker>(app).build().doWork()
            assertEquals(ListenableWorker.Result.success(), result)
            assertEquals(1, notified.size)
        }

    @Test
    fun `the schedule follows the interval, and off cancels it`() {
        WorkManagerTestInitHelper.initializeTestWorkManager(
            app,
            Configuration.Builder().setExecutor(SynchronousExecutor()).build(),
        )
        val workManager = WorkManager.getInstance(app)
        val scheduler = RefreshScheduler({ workManager }, settings)

        fun work() = workManager.getWorkInfosForUniqueWork(RefreshScheduler.WORK_NAME).get().last()

        scheduler.apply(300)
        assertEquals(TimeUnit.HOURS.toMillis(5), work().periodicityInfo!!.repeatIntervalMillis)
        assertEquals(WorkInfo.State.ENQUEUED, work().state)
        scheduler.apply(15) // WorkManager's shortest period
        assertEquals(TimeUnit.MINUTES.toMillis(15), work().periodicityInfo!!.repeatIntervalMillis)
        scheduler.apply(0)
        assertEquals(WorkInfo.State.CANCELLED, work().state)
    }

    @Test
    fun `settings keep the interval and refuse ones not offered`() =
        runBlocking {
            assertEquals(300, settings.current().refreshIntervalMinutes) // the plan: every 5 hours
            settings.setRefreshIntervalMinutes(1440)
            assertEquals(1440, settings.current().refreshIntervalMinutes)
            val refused = runCatching { settings.setRefreshIntervalMinutes(5) }
            assertTrue(refused.exceptionOrNull() is IllegalArgumentException)
        }
}
