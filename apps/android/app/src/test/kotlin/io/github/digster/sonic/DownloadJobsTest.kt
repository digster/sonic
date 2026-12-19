package io.github.digster.sonic

import android.app.Application
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.test.core.app.ApplicationProvider
import androidx.work.Configuration
import androidx.work.ListenableWorker
import androidx.work.NetworkType
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.testing.SynchronousExecutor
import androidx.work.testing.TestListenableWorkerBuilder
import androidx.work.testing.WorkManagerTestInitHelper
import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.RefreshResult
import io.github.digster.sonic.core.data.db.DownloadState
import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.download.AutoDownload
import io.github.digster.sonic.core.data.download.DownloadRepository
import io.github.digster.sonic.core.data.download.EpisodeDownloader
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.download.DownloadEnvironment
import io.github.digster.sonic.download.DownloadWorker
import io.github.digster.sonic.download.Downloads
import io.github.digster.sonic.settings.Settings
import io.github.digster.sonic.settings.SettingsRepository
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import okio.Buffer
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** An application that hands download jobs a test database and folder. */
class DownloadTestApp :
    Application(),
    DownloadEnvironment.Provider {
    lateinit var environment: DownloadEnvironment
    override val downloadEnvironment: DownloadEnvironment get() = environment
}

/** The download job and its scheduling, with WorkManager's test driver and a local HTTP server. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], application = DownloadTestApp::class)
class DownloadJobsTest {
    @get:Rule
    val folder = TemporaryFolder()

    private val app: DownloadTestApp = ApplicationProvider.getApplicationContext()
    private lateinit var server: MockWebServer
    private lateinit var db: SonicDatabase
    private lateinit var repository: DownloadRepository
    private lateinit var settings: SettingsRepository
    private lateinit var downloads: Downloads
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private val show = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    private val a = EpisodeRef(show, "a")
    private val audio = ByteArray(5000) { (it % 199).toByte() }

    @Before
    fun setUp() =
        runBlocking {
            server = MockWebServer().apply { start() }
            db = SonicDatabase.inMemory(app)
            repository = DownloadRepository(db, folder.newFolder("downloads"), Clock { 1_000 })
            app.environment =
                object : DownloadEnvironment {
                    override val repository = this@DownloadJobsTest.repository
                    override val downloader = EpisodeDownloader()
                }
            settings =
                SettingsRepository(PreferenceDataStoreFactory.create { folder.newFile("settings.preferences_pb") })
            WorkManagerTestInitHelper.initializeTestWorkManager(
                app,
                Configuration.Builder().setExecutor(SynchronousExecutor()).build(),
            )
            downloads = Downloads({ WorkManager.getInstance(app) }, repository, settings)
            db.podcasts().upsert(
                PodcastEntity(
                    id = show,
                    feedUrl = "https://feeds.example.com/show.xml",
                    title = "Show",
                    author = null,
                    description = null,
                    imageUrl = null,
                    link = null,
                    language = null,
                    explicit = null,
                    type = null,
                    subscribedAt = 0,
                    changedAt = 0,
                ),
            )
            db.episodes().upsert(listOf(episode("a"), episode("b")))
        }

    @After
    fun tearDown() {
        scope.cancel()
        db.close()
        server.close()
    }

    private fun episode(guid: String) =
        EpisodeEntity(
            podcastId = show,
            guid = guid,
            title = "Episode $guid",
            publishedAt = 0,
            enclosureUrl = server.url("/$guid.mp3").toString(),
            enclosureType = "audio/mpeg",
            enclosureLength = null,
            durationSec = 60,
            season = null,
            episode = null,
            episodeType = null,
            explicit = null,
            link = null,
            imageUrl = null,
            description = null,
            chaptersUrl = null,
            firstSeenAt = 0,
        )

    private suspend fun runJob(
        ref: EpisodeRef,
        attempt: Int = 0,
    ): ListenableWorker.Result =
        TestListenableWorkerBuilder<DownloadWorker>(app)
            .setInputData(DownloadWorker.inputFor(ref))
            .setRunAttemptCount(attempt)
            .build()
            .doWork()

    private fun work(ref: EpisodeRef): WorkInfo? =
        WorkManager
            .getInstance(app)
            .getWorkInfosForUniqueWork(Downloads.workName(ref))
            .get()
            .lastOrNull()

    @Test
    fun `a job downloads the file and marks it done`() =
        runBlocking {
            server.enqueue(
                MockResponse
                    .Builder()
                    .addHeader("Content-Type", "audio/mpeg")
                    .body(Buffer().write(audio))
                    .build(),
            )
            repository.request(a)
            assertEquals(ListenableWorker.Result.success(), runJob(a))
            val done = repository.get(a)!!
            assertEquals(DownloadState.DONE, done.state)
            assertEquals(audio.size.toLong(), done.bytesDone)
            assertArrayEquals(audio, repository.localFile(a)!!.readBytes())
        }

    @Test
    fun `a job for a removed download does nothing`() =
        runBlocking {
            assertEquals(ListenableWorker.Result.success(), runJob(a))
            assertEquals(0, server.requestCount)
        }

    @Test
    fun `a busy server is retried a few times before the download fails, and a missing file fails at once`() =
        runBlocking {
            repository.request(a)
            server.enqueue(MockResponse.Builder().code(503).build())
            assertEquals(ListenableWorker.Result.retry(), runJob(a))
            assertEquals(DownloadState.QUEUED, repository.get(a)!!.state)

            server.enqueue(MockResponse.Builder().code(503).build())
            assertEquals(ListenableWorker.Result.failure(), runJob(a, attempt = DownloadWorker.MAX_ATTEMPTS - 1))
            assertEquals(DownloadState.FAILED, repository.get(a)!!.state)

            repository.request(a)
            server.enqueue(MockResponse.Builder().code(404).build())
            assertEquals(ListenableWorker.Result.failure(), runJob(a))
            assertEquals("HTTP 404", repository.get(a)!!.error)
        }

    @Test
    fun `downloads wait for Wi-Fi when asked to, and are rescheduled when that changes`() =
        runBlocking {
            downloads.start(scope)
            assertTrue(downloads.download(a))
            assertEquals(NetworkType.UNMETERED, work(a)!!.constraints.requiredNetworkType)
            assertEquals(false, downloads.download(a)) // already on its way: one job only

            settings.setWifiOnly(false)
            withTimeout(5_000) {
                while (work(a)?.constraints?.requiredNetworkType != NetworkType.CONNECTED) delay(20)
            }
        }

    @Test
    fun `removing cancels the job and forgets the download`() =
        runBlocking {
            downloads.download(a)
            downloads.remove(a)
            assertNull(repository.get(a))
            assertEquals(WorkInfo.State.CANCELLED, work(a)!!.state)
        }

    @Test
    fun `a refresh downloads new episodes as Settings say`() =
        runBlocking {
            val found = listOf(RefreshResult(show, newGuids = listOf("b", "a")))
            downloads.afterRefresh(found)
            assertNull(work(EpisodeRef(show, "b"))) // off by default
            settings.setAutoDownload(AutoDownload.LATEST)
            downloads.afterRefresh(found)
            assertEquals(WorkInfo.State.ENQUEUED, work(EpisodeRef(show, "b"))!!.state)
            assertNull(work(a))
            assertTrue(repository.get(EpisodeRef(show, "b"))!!.automatic)
        }

    @Test
    fun `played downloads are removed when the setting is on`() =
        runBlocking {
            repository.request(a)
            repository.fileFor(repository.get(a)!!).writeBytes(audio)
            repository.finished(a, audio.size.toLong())
            downloads.start(scope)
            ListeningRepository(db, Clock { 2_000 })
                .markPlayed(show, "a", true)
            withTimeout(5_000) { while (repository.get(a) != null) delay(20) }
        }

    @Test
    fun `settings start from their defaults and keep what is set`() =
        runBlocking {
            assertEquals(Settings(), settings.current())
            settings.setRemoveAfterPlaying(false)
            settings.setAutoDownload(AutoDownload.ALL)
            assertEquals(
                Settings(wifiOnly = true, autoDownload = AutoDownload.ALL, removeAfterPlaying = false),
                settings.current(),
            )
        }
}
