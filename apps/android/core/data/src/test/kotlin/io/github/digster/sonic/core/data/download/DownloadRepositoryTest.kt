package io.github.digster.sonic.core.data.download

import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.ListeningRepository
import io.github.digster.sonic.core.data.RefreshResult
import io.github.digster.sonic.core.data.db.DownloadState
import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.PlaylistEntity
import io.github.digster.sonic.core.data.db.PlaylistItemEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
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
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class DownloadRepositoryTest {
    @get:Rule
    val folder = TemporaryFolder()

    private lateinit var db: SonicDatabase
    private lateinit var downloads: DownloadRepository
    private var now = 1_000_000L

    private val show = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    private val other = "9b024349-ccf0-5f69-a609-6b82873eab3c"
    private val a = EpisodeRef(show, "a")
    private val b = EpisodeRef(show, "b")

    @Before
    fun setUp() =
        runTest {
            db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
            downloads = DownloadRepository(db, folder.newFolder("downloads"), Clock { now })
            db.podcasts().upsert(podcast(show, autoDownload = null))
            db.podcasts().upsert(podcast(other, autoDownload = "all"))
            db.episodes().upsert(
                listOf(episode(show, "a"), episode(show, "b"), episode(other, "x"), episode(other, "y")),
            )
        }

    @After
    fun tearDown() = db.close()

    private fun podcast(
        id: String,
        autoDownload: String?,
    ) = PodcastEntity(
        id = id,
        feedUrl = "https://feeds.example.com/$id.xml",
        title = "Show $id",
        author = null,
        description = null,
        imageUrl = null,
        link = null,
        language = null,
        explicit = null,
        type = null,
        autoDownload = autoDownload,
        subscribedAt = 0,
        changedAt = 0,
    )

    private fun episode(
        podcastId: String,
        guid: String,
    ) = EpisodeEntity(
        podcastId = podcastId,
        guid = guid,
        title = "Episode $guid",
        publishedAt = 0,
        enclosureUrl = "https://media.example.com/$guid.mp3?token=1",
        enclosureType = "audio/mpeg",
        enclosureLength = null,
        durationSec = 1800,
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

    @Test
    fun `a request is queued once, with the episode's audio address and a safe file name`() =
        runTest {
            val queued = downloads.request(a)!!
            assertEquals(DownloadState.QUEUED, queued.state)
            assertEquals("https://media.example.com/a.mp3?token=1", queued.url)
            assertTrue(queued.fileName.matches(Regex("""$show-[0-9a-f]{24}\.mp3""")))
            assertNull(downloads.request(a)) // already on its way
            assertNull(downloads.request(EpisodeRef(show, "unknown"))) // no audio address known
        }

    @Test
    fun `an episode from a show not followed downloads from a playlist's cached address`() =
        runTest {
            val stranger = EpisodeRef("00000000-0000-4000-8000-000000000001", "news-1")
            db.playlists().upsert(PlaylistEntity("p", "Commute", 0, 0))
            db.playlists().insertItems(
                listOf(
                    PlaylistItemEntity(
                        "p",
                        0,
                        stranger.podcastId,
                        stranger.guid,
                        enclosureUrl = "https://media.example.com/news.m4a",
                    ),
                ),
            )
            assertEquals("https://media.example.com/news.m4a", downloads.request(stranger)!!.url)
        }

    @Test
    fun `a download runs through its states, and the finished file plays instead of streaming`() =
        runTest {
            val queued = downloads.request(a)!!
            downloads.started(a)
            downloads.progress(a, 500, 1000)
            assertEquals(DownloadState.DOWNLOADING, downloads.get(a)!!.state)
            assertEquals(500L, downloads.get(a)!!.bytesDone)
            val file = downloads.fileFor(queued).apply { writeBytes(ByteArray(1000)) }
            downloads.finished(a, 1000)
            downloads.progress(a, 900, 1000) // a late report does not undo the end
            assertEquals(DownloadState.DONE, downloads.get(a)!!.state)
            assertEquals(1000L, downloads.observeBytesOnDisk().first())
            assertEquals(file, downloads.localFile(a))

            val listening = ListeningRepository(db, Clock { now }, downloads)
            // A speaker cannot read this phone's files: it is given the address it came from.
            assertEquals("https://media.example.com/a.mp3?token=1", listening.playable(a.podcastId, a.guid)!!.streamUrl)
            assertEquals(
                android.net.Uri
                    .fromFile(file)
                    .toString(),
                listening.playable(show, "a")!!.audioUrl,
            )
            assertEquals("https://media.example.com/b.mp3?token=1", listening.playable(show, "b")!!.audioUrl)
        }

    @Test
    fun `a failure is recorded with its reason, and asking again starts afresh`() =
        runTest {
            val queued = downloads.request(a)!!
            downloads.started(a)
            val part = File(downloads.fileFor(queued).path + EpisodeDownloader.PART_SUFFIX).apply { writeText("half") }
            downloads.failed(a, "HTTP 404")
            assertEquals(DownloadState.FAILED, downloads.get(a)!!.state)
            assertEquals("HTTP 404", downloads.get(a)!!.error)
            assertFalse(part.exists())
            assertNull(downloads.localFile(a))
            assertNotNull(downloads.request(a))
            assertEquals(DownloadState.QUEUED, downloads.get(a)!!.state)
        }

    @Test
    fun `removing takes the record and the file`() =
        runTest {
            val file = downloads.fileFor(downloads.request(a)!!).apply { writeText("audio") }
            downloads.finished(a, 5)
            downloads.remove(a)
            assertNull(downloads.get(a))
            assertFalse(file.exists())
        }

    @Test
    fun `played downloads are offered for removal`() =
        runTest {
            downloads.fileFor(downloads.request(a)!!).writeText("audio")
            downloads.finished(a, 5)
            downloads.request(b)
            assertEquals(emptyList<Any>(), downloads.observePlayedDone().first())
            ListeningRepository(db, Clock { now }).markPlayed(show, "a", true)
            ListeningRepository(db, Clock { now }).markPlayed(show, "b", true) // not finished: not offered
            assertEquals(listOf("a"), downloads.observePlayedDone().first().map { it.episodeGuid })
        }

    @Test
    fun `an episode downloaded after it was played, to hear again, is not removed`() =
        runTest {
            ListeningRepository(db, Clock { now }).markPlayed(show, "a", true)
            now += 60_000
            downloads.fileFor(downloads.request(a)!!).writeText("audio")
            downloads.finished(a, 5)
            assertEquals(emptyList<Any>(), downloads.observePlayedDone().first())
        }

    @Test
    fun `automatic downloads follow each show's choice, else the default, and skip what is done`() =
        runTest {
            val results =
                listOf(
                    RefreshResult(show, newGuids = listOf("b", "a")),
                    RefreshResult(other, newGuids = listOf("y", "x")),
                )
            // The first show has no choice of its own: the default decides.
            assertEquals(
                listOf(b, EpisodeRef(other, "y"), EpisodeRef(other, "x")),
                downloads.automaticPicks(results, AutoDownload.LATEST),
            )
            assertEquals(
                listOf(EpisodeRef(other, "y"), EpisodeRef(other, "x")),
                downloads.automaticPicks(results, AutoDownload.OFF),
            )
            // Already downloading, or played elsewhere: skipped.
            downloads.request(EpisodeRef(other, "y"))
            ListeningRepository(db, Clock { now }).markPlayed(other, "x", true)
            assertEquals(emptyList<EpisodeRef>(), downloads.automaticPicks(results, AutoDownload.OFF))
            // A failed refresh picks nothing.
            assertEquals(
                emptyList<EpisodeRef>(),
                downloads.automaticPicks(
                    listOf(RefreshResult(show, listOf("a"), error = "HTTP 500")),
                    AutoDownload.ALL,
                ),
            )
        }

    @Test
    fun `reconcile forgets downloads whose files went, and deletes files nothing points to`() =
        runTest {
            downloads.request(a)
            downloads.finished(a, 5) // its file was never written: lost
            val stray = File(downloads.directory, "left-over.mp3").apply { writeText("x") }
            val kept = downloads.fileFor(downloads.request(b)!!)
            val keptPart = File(kept.path + EpisodeDownloader.PART_SUFFIX).apply { writeText("half") }
            assertEquals(1 to 1, downloads.reconcile())
            assertNull(downloads.get(a))
            assertFalse(stray.exists())
            assertTrue(keptPart.exists())
        }

    @Test
    fun `file names are stable and keep only plain extensions`() {
        val ref = EpisodeRef(show, "https://example.com/guid/1")
        val name = DownloadRepository.fileName(ref, "https://cdn.example.com/a/b/episode.MP3?x=1#t")
        assertEquals(name, DownloadRepository.fileName(ref, "https://cdn.example.com/a/b/episode.MP3?x=1#t"))
        assertTrue(name.endsWith(".mp3"))
        assertTrue(DownloadRepository.fileName(ref, "https://cdn.example.com/play?id=9").endsWith(".audio"))
        assertTrue(DownloadRepository.fileName(ref, "https://cdn.example.com/a.b/track").endsWith(".audio"))
    }

    @Test
    fun `auto-download values read as the contract writes them`() {
        assertEquals(AutoDownload.LATEST, AutoDownload.of("latest"))
        assertNull(AutoDownload.of(null))
        assertNull(AutoDownload.of("weekly")) // from a newer app: fall back to the default
        assertEquals(listOf("n1"), AutoDownload.LATEST.pick(listOf("n1", "n2")))
    }
}
