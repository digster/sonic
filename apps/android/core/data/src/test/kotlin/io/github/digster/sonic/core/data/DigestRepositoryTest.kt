package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.ProgressEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.sync.DigestFiles
import io.github.digster.sonic.core.data.sync.DriveSync
import io.github.digster.sonic.core.data.sync.LocalSyncData
import io.github.digster.sonic.core.data.sync.SyncCache
import io.github.digster.sonic.core.data.transcripts.TranscriptParagraph
import io.github.digster.sonic.core.data.transcripts.TranscriptRepository
import io.github.digster.sonic.core.data.transcripts.TranscriptResult
import io.github.digster.sonic.core.drive.DriveException
import io.github.digster.sonic.core.drive.InMemoryDrive
import io.github.digster.sonic.core.model.Chapter
import io.github.digster.sonic.core.model.EpisodeDigest
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.sync.MergeMode
import io.github.digster.sonic.core.sync.json.JsonObject
import io.github.digster.sonic.core.sync.json.StrictJsonParser
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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
import java.time.Instant

/** Digests and transcripts that the Mac made, from Drive to what the phone's screens and player ask for. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class DigestRepositoryTest {
    @get:Rule
    val temp = TemporaryFolder()

    private val drive = InMemoryDrive()
    private lateinit var folder: String
    private lateinit var db: SonicDatabase
    private lateinit var sync: DriveSync
    private lateinit var digests: DigestRepository
    private lateinit var transcripts: TranscriptRepository
    private val show = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    private val ref = EpisodeRef(show, "ep-1")

    @Before
    fun setUp() =
        runTest {
            folder = drive.createFolder("Sonic").id
            db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
            val now = Instant.parse("2026-12-24T12:00:00Z").toEpochMilli()
            sync = DriveSync(LocalSyncData(db), drive, SyncCache(temp.newFolder()), { now }, "sonic-android/0.2.0")
            digests = DigestRepository(db)
            transcripts = TranscriptRepository(db, fetchMade = { sync.transcript(folder, it) })
        }

    @After
    fun tearDown() = db.close()

    /** What the Mac wrote. */
    private fun macWrote(
        text: String,
        changedAt: String = "2026-12-23T18:00:00.000Z",
        more: String = "",
    ) {
        val head = """"schemaVersion": 1, "generatedBy": "sonic-mac/0.2.0", "updatedAt": "$changedAt", "removed": []"""
        val key = """"podcastId": "$show", "episodeGuid": "ep-1", "changedAt": "$changedAt", "audioMs": 317000"""
        drive.write(
            folder,
            "digests.json",
            """{$head, "digests": [{$key, "summary": "Old apples.", "points": ["Eleven are left."],
                "chapters": [{"startMs": 0, "title": "Hello"}], "ads": [{"startMs": 130020, "endMs": 171180}],
                "hasTranscript": true$more}]}""".toByteArray(),
        )
        drive.write(
            folder,
            DigestFiles.transcriptName(ref),
            """{$head, "episodes": [{$key, "paragraphs": [{"startMs": 61200, "text": "$text"}]}]}"""
                .toByteArray(),
        )
    }

    @Test
    fun `a transcript's file is named as the contract says`() {
        val root = System.getProperty("sonic.repoRoot") ?: error("sonic.repoRoot is not set")
        val file =
            StrictJsonParser.parse(
                File(root, "schema/fixtures/ids/transcript-file.json").readBytes(),
            ) as JsonObject
        val vectors = file.array("vectors")!!.map { it as JsonObject }
        assertTrue(vectors.isNotEmpty())
        for (vector in vectors) {
            val named = EpisodeRef(vector.string("podcastId")!!, vector.string("episodeGuid")!!)
            assertEquals(vector.string("file"), DigestFiles.transcriptName(named))
        }
    }

    @Test
    fun `a digest arrives with a sync, and its transcript when it is opened`() =
        runTest {
            macWrote("Let us start.")
            assertFalse(transcripts.isAvailable(ref).first())
            sync.sync(folder, MergeMode.SYNC)
            val expected =
                EpisodeDigest(
                    audioMs = 317_000,
                    summary = "Old apples.",
                    points = listOf("Eleven are left."),
                    chapters = listOf(Chapter(0, "Hello")),
                    ads = listOf(EpisodeDigest.Ad(130_020, 171_180)),
                    hasTranscript = true,
                )
            assertEquals(expected, digests.get(ref))
            assertEquals(expected, digests.observe(ref).first())
            assertTrue(transcripts.isAvailable(ref).first())
            assertNull(db.transcripts().get(show, "ep-1"))
            val found =
                TranscriptResult.Found(
                    listOf(TranscriptParagraph(61_200, null, "Let us start.")),
                    isMade = true,
                )
            assertEquals(found, transcripts.get(ref))

            // Kept: the next time needs no network.
            drive.failNext = DriveException.Unavailable("no network")
            assertEquals(found, transcripts.get(ref))
        }

    @Test
    fun `where other audio was played, the transcript has no times`() =
        runTest {
            macWrote("Let us start.")
            sync.sync(folder, MergeMode.SYNC)
            db.progress().upsert(ProgressEntity(show, "ep-1", 5, 317, played = false, changedAt = 0))
            assertEquals(61_200L, (transcripts.get(ref) as TranscriptResult.Found).paragraphs.single().startMs)
            db.progress().upsert(ProgressEntity(show, "ep-1", 5, 290, played = false, changedAt = 0))
            assertNull((transcripts.get(ref) as TranscriptResult.Found).paragraphs.single().startMs)
        }

    @Test
    fun `without a network the transcript can be asked for again`() =
        runTest {
            macWrote("Let us start.")
            sync.sync(folder, MergeMode.SYNC)
            drive.failNext = DriveException.Unavailable("no network")
            assertTrue(transcripts.get(ref) is TranscriptResult.Failed)
            assertTrue(transcripts.get(ref) is TranscriptResult.Found)
        }

    @Test
    fun `made again on the Mac, the new one is read`() =
        runTest {
            macWrote("First.")
            sync.sync(folder, MergeMode.SYNC)
            transcripts.get(ref)
            macWrote("Better.", changedAt = "2026-12-23T19:00:00.000Z")
            sync.sync(folder, MergeMode.SYNC)
            val found = transcripts.get(ref) as TranscriptResult.Found
            assertEquals("Better.", found.paragraphs.single().text)
        }

    @Test
    fun `the phone sends nothing back, and loses nothing of a newer Sonic's`() =
        runTest {
            macWrote("First.", more = """, "mood": "calm"""")
            val before = drive.read(folder, "digests.json")
            val report = sync.sync(folder, MergeMode.SYNC)
            assertFalse("digests.json" in report.uploaded)
            assertArrayEquals(before, drive.read(folder, "digests.json"))
            assertTrue("calm" in db.digests().get(show, "ep-1")!!.recordJson)
        }

    @Test
    fun `the publisher's transcript comes before the Mac's`() =
        runTest {
            macWrote("Made.")
            sync.sync(folder, MergeMode.SYNC)
            db.episodes().upsert(listOf(episode(transcriptUrl = "https://nowhere.invalid/a.vtt")))
            // It is asked for, and fails: the Mac's is not put in its place.
            assertTrue(transcripts.get(ref) is TranscriptResult.Failed)
        }

    private fun episode(transcriptUrl: String?) =
        EpisodeEntity(
            podcastId = show,
            guid = "ep-1",
            title = "A",
            publishedAt = null,
            enclosureUrl = null,
            enclosureType = null,
            enclosureLength = null,
            durationSec = null,
            season = null,
            episode = null,
            episodeType = null,
            explicit = null,
            link = null,
            imageUrl = null,
            description = null,
            chaptersUrl = null,
            transcriptUrl = transcriptUrl,
            firstSeenAt = 0,
        )
}
