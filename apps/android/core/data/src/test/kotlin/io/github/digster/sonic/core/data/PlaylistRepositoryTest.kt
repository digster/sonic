package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.SavedEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.time.Instant

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class PlaylistRepositoryTest {
    private lateinit var db: SonicDatabase

    // A realistic clock: imports compare the file's times with this device's.
    private var now = Instant.parse("2026-12-19T12:00:00Z").toEpochMilli()
    private lateinit var playlists: PlaylistRepository

    private val followed = "917393e3-1b1e-5cef-ace4-edaa54e1f810"
    private val notFollowed = "9b024349-ccf0-5f69-a609-6b82873eab3c"
    private val a = EpisodeRef(followed, "a")
    private val b = EpisodeRef(followed, "b")
    private val c = EpisodeRef(followed, "c")

    @Before
    fun setUp() =
        runTest {
            db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
            playlists = PlaylistRepository(db, Clock { now })
            db.podcasts().upsert(
                PodcastEntity(
                    id = followed,
                    feedUrl = "https://feeds.example.com/curious-minds.xml",
                    title = "Curious Minds",
                    author = null,
                    description = null,
                    imageUrl = "https://cdn.example.com/show.jpg",
                    link = null,
                    language = null,
                    explicit = null,
                    type = null,
                    subscribedAt = 0,
                    changedAt = 0,
                ),
            )
            db.episodes().upsert(listOf(episode("a"), episode("b"), episode("c")))
        }

    @After
    fun tearDown() = db.close()

    private fun episode(guid: String) =
        EpisodeEntity(
            podcastId = followed,
            guid = guid,
            title = "Episode $guid",
            publishedAt = 0,
            enclosureUrl = "https://media.example.com/$guid.mp3",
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

    private suspend fun refs(id: String) = playlists.observeItems(id).first().map { EpisodeRef(it.podcastId, it.guid) }

    /** The one item of a playlist that has one. */
    private suspend fun onlyItem(id: String) = db.playlists().items(id).single()

    private suspend fun changedAt(id: String) = db.playlists().get(id)!!.changedAt

    @Test
    fun `create, rename and delete, each stamped, with a removal marker on delete`() =
        runTest {
            val id = playlists.create("  Commute ")
            assertEquals("Commute", db.playlists().get(id)!!.name)
            assertEquals(now, db.playlists().get(id)!!.createdAt)

            now += 1000
            playlists.rename(id, "Morning")
            assertEquals("Morning", db.playlists().get(id)!!.name)
            assertEquals(now, changedAt(id))

            now += 1000
            playlists.rename(id, "Morning") // the same name is no change
            assertEquals(now - 1000, changedAt(id))

            playlists.add(id, a)
            playlists.delete(id)
            assertNull(db.playlists().get(id))
            assertEquals(emptyList<Any>(), db.playlists().items(id))
            assertEquals(listOf(id), db.removals().forKind("playlists").map { it.key1 })
        }

    @Test
    fun `names follow the contract`() {
        assertFalse(PlaylistRepository.isValidName("   "))
        assertTrue(PlaylistRepository.isValidName("x".repeat(200)))
        assertFalse(PlaylistRepository.isValidName("x".repeat(201)))
        // 200 emoji are 400 UTF-16 units but 200 code points: allowed.
        assertTrue(PlaylistRepository.isValidName("\uD83C\uDFA7".repeat(200)))
    }

    @Test
    fun `items are added once, removed and reordered, and each change stamps the playlist`() =
        runTest {
            val id = playlists.create("Mix")
            assertTrue(playlists.add(id, a))
            assertTrue(playlists.add(id, b))
            assertFalse(playlists.add(id, a)) // an episode appears at most once
            assertTrue(playlists.add(id, c))
            assertEquals(listOf(a, b, c), refs(id))
            // The library's details are cached on the item, for other devices.
            val cached = db.playlists().items(id).first()
            assertEquals("Episode a", cached.title)
            assertEquals("Curious Minds", cached.podcastTitle)
            assertEquals("https://media.example.com/a.mp3", cached.enclosureUrl)

            now += 1000
            playlists.reorder(id, listOf(c, a))
            assertEquals(listOf(c, a, b), refs(id)) // b, left out, keeps its place at the end
            assertEquals(now, changedAt(id))
            assertEquals(listOf(0, 1, 2), db.playlists().items(id).map { it.position })

            now += 1000
            playlists.remove(id, a)
            assertEquals(listOf(c, b), refs(id))
            assertEquals(now, changedAt(id))

            now += 1000
            playlists.remove(id, a) // not there: nothing changes
            assertEquals(now - 1000, changedAt(id))
        }

    private val importFile =
        """
        {
          "generatedBy": "sonic-tools/0.1.0",
          "playlists": [
            {
              "changedAt": "2026-12-16T07:00:00.000Z",
              "createdAt": "2026-12-01T07:00:00.000Z",
              "id": "6f1c2d3e-4a5b-4c6d-8e7f-901a2b3c4d5e",
              "items": [
                {
                  "durationSec": 1520,
                  "enclosureUrl": "https://media.example.com/news.mp3",
                  "episodeGuid": "news-1",
                  "feedUrl": "https://feeds.example.com/news.xml",
                  "podcastId": "$notFollowed",
                  "podcastTitle": "Podnews",
                  "publishedAt": "2026-12-15T05:00:00.000Z",
                  "title": "Monday's news",
                  "x-rating": 5
                },
                { "episodeGuid": "a", "podcastId": "$followed" },
                { "episodeGuid": "gone", "podcastId": "$notFollowed", "title": "No audio known" }
              ],
              "name": "Commute",
              "source": "spotify",
              "x-colour": "teal"
            }
          ],
          "removed": [{ "id": "3c1d6b8e-7f2a-5e4b-9c0d-1a2b3c4d5e6f", "removedAt": "2026-12-05T18:00:00.000Z" }],
          "schemaVersion": 1,
          "updatedAt": "2026-12-18T18:03:00.000Z"
        }
        """.trimIndent()

    @Test
    fun `an imported playlist keeps its id, cached details and unknown fields`() =
        runTest {
            val result = playlists.import(importFile.toByteArray())
            assertEquals(PlaylistImportResult.Imported(added = 1, unchanged = 0), result)
            val id = "6f1c2d3e-4a5b-4c6d-8e7f-901a2b3c4d5e"
            val playlist = db.playlists().get(id)!!
            assertEquals("Commute", playlist.name)
            assertEquals("spotify", playlist.source)
            assertEquals(Instant.parse("2026-12-01T07:00:00Z").toEpochMilli(), playlist.createdAt)
            assertEquals(now, playlist.changedAt) // the import is this device's newest change
            assertEquals("""{"x-colour":"teal"}""", playlist.extrasJson?.replace(Regex("\\s"), ""))

            val rows = playlists.observeItems(id).first()
            assertEquals(listOf("news-1", "a", "gone"), rows.map { it.guid })
            // Not followed: the cache supplies what the list shows, and the audio to play.
            assertEquals("Monday's news", rows[0].title)
            assertEquals("Podnews", rows[0].podcastTitle)
            assertEquals(1520L, rows[0].durationSec)
            assertTrue(rows[0].playable)
            // Followed: the library's own copy wins.
            assertEquals("Episode a", rows[1].title)
            assertTrue(rows[1].playable)
            // Neither knows the audio.
            assertFalse(rows[2].playable)
            assertEquals(
                """{"x-rating":5}""",
                db
                    .playlists()
                    .items(id)[0]
                    .extrasJson
                    ?.replace(Regex("\\s"), ""),
            )
            // The file's removals are not applied: an import only adds.
            assertEquals(emptyList<Any>(), db.removals().forKind("playlists"))

            val listening = ListeningRepository(db, Clock { now })
            val news = listening.playable(notFollowed, "news-1")!!
            assertEquals("https://media.example.com/news.mp3", news.audioUrl)
            assertEquals("Monday's news", news.title)
            assertEquals("Podnews", news.podcastTitle)
            assertNull(listening.playable(notFollowed, "gone"))
        }

    @Test
    fun `an episode of a show not followed takes its details to another playlist`() =
        runTest {
            playlists.import(importFile.toByteArray())
            val news = EpisodeRef(notFollowed, "news-1")
            val mix = playlists.create("Mix")
            assertTrue(playlists.add(mix, news))

            val item = onlyItem(mix)
            assertEquals("Monday's news", item.title)
            assertEquals("Podnews", item.podcastTitle)
            assertEquals("https://feeds.example.com/news.xml", item.feedUrl)
            assertEquals("https://media.example.com/news.mp3", item.enclosureUrl)
            assertEquals(Instant.parse("2026-12-15T05:00:00Z").toEpochMilli(), item.publishedAt)
            assertEquals(1520L, item.durationSec)

            // So it is still listed and still plays once the playlist it came with is gone.
            playlists.delete("6f1c2d3e-4a5b-4c6d-8e7f-901a2b3c4d5e")
            val row = playlists.observeItems(mix).first().single()
            assertEquals("Monday's news", row.title)
            assertTrue(row.playable)
            assertEquals(
                "https://media.example.com/news.mp3",
                ListeningRepository(db, Clock { now }).playable(notFollowed, "news-1")!!.audioUrl,
            )
        }

    @Test
    fun `of several copies of an episode the one that knows the audio is taken, else any`() =
        runTest {
            playlists.import(importFile.toByteArray())
            val gone = EpisodeRef(notFollowed, "gone")
            val mix = playlists.create("Mix")
            assertTrue(playlists.add(mix, gone))
            // Its title is all anything knows of it, and it goes along.
            assertEquals("No audio known", onlyItem(mix).title)
            assertNull(onlyItem(mix).enclosureUrl)

            // A saved copy that has the audio is better than a playlist's that has not.
            db.saved().upsert(
                SavedEntity(
                    podcastId = notFollowed,
                    episodeGuid = "gone",
                    savedAt = now,
                    changedAt = now,
                    title = "Found again",
                    enclosureUrl = "https://media.example.com/found.mp3",
                ),
            )
            val other = playlists.create("Other")
            assertTrue(playlists.add(other, gone))
            assertEquals("Found again", onlyItem(other).title)
            assertEquals("https://media.example.com/found.mp3", onlyItem(other).enclosureUrl)

            // And so is one playlist's copy over another's, whichever was made first.
            db.saved().delete(notFollowed, "gone")
            val third = playlists.create("Third")
            assertTrue(playlists.add(third, gone))
            assertEquals("https://media.example.com/found.mp3", onlyItem(third).enclosureUrl)
        }

    @Test
    fun `importing again changes nothing, unless the file is newer`() =
        runTest {
            playlists.import(importFile.toByteArray())
            val id = "6f1c2d3e-4a5b-4c6d-8e7f-901a2b3c4d5e"
            playlists.rename(id, "Mine now")
            assertEquals(PlaylistImportResult.Imported(0, 1), playlists.import(importFile.toByteArray()))
            assertEquals("Mine now", db.playlists().get(id)!!.name)

            // A file edited after the local copy replaces it.
            val newer = importFile.replace("2026-12-16T07:00:00.000Z", "2030-01-01T00:00:00.000Z")
            assertEquals(PlaylistImportResult.Imported(1, 0), playlists.import(newer.toByteArray()))
            assertEquals("Commute", db.playlists().get(id)!!.name)
        }

    @Test
    fun `a deleted playlist comes back when imported, and its marker goes`() =
        runTest {
            playlists.import(importFile.toByteArray())
            val id = "6f1c2d3e-4a5b-4c6d-8e7f-901a2b3c4d5e"
            playlists.delete(id)
            assertEquals(1, db.removals().forKind("playlists").size)
            assertEquals(PlaylistImportResult.Imported(1, 0), playlists.import(importFile.toByteArray()))
            assertEquals(3, db.playlists().items(id).size)
            assertEquals(emptyList<Any>(), db.removals().forKind("playlists"))
        }

    @Test
    fun `files that are not playlists, or are newer, are refused untouched`() =
        runTest {
            assertTrue(playlists.import("not json".toByteArray()) is PlaylistImportResult.Rejected)
            val duplicate =
                importFile.replace(
                    "\"episodeGuid\": \"gone\", \"podcastId\": \"$notFollowed\"",
                    "\"episodeGuid\": \"a\", \"podcastId\": \"$followed\"",
                )
            assertTrue(playlists.import(duplicate.toByteArray()) is PlaylistImportResult.Rejected)
            val newer = importFile.replace("\"schemaVersion\": 1", "\"schemaVersion\": 2")
            assertEquals(PlaylistImportResult.Newer, playlists.import(newer.toByteArray()))
            assertEquals(emptyList<Any>(), playlists.observeAll().first())
        }

    @Test
    fun `the library lists playlists by name with their sizes`() =
        runTest {
            val z = playlists.create("zebra")
            val m = playlists.create("Mix")
            playlists.add(m, a)
            playlists.add(m, b)
            assertEquals(
                listOf("Mix" to 2, "zebra" to 0),
                playlists.observeAll().first().map { it.name to it.itemCount },
            )
            assertEquals(z, playlists.observeAll().first()[1].id)
        }
}
