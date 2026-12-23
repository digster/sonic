package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.PlaylistEntity
import io.github.digster.sonic.core.data.db.PlaylistItemEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.RemovalEntity
import io.github.digster.sonic.core.data.db.SavedEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.SharedEpisode
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.time.ZoneOffset

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class ListeningRepositoryTest {
    private lateinit var db: SonicDatabase
    private var now = 5_000_000L
    private lateinit var repo: ListeningRepository

    @Before
    fun setUp() =
        runTest {
            db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
            repo = ListeningRepository(db, Clock { now })
            db.podcasts().upsert(
                PodcastEntity(
                    id = "p",
                    feedUrl = "https://feeds.example.com/p.xml",
                    title = "Show",
                    author = null,
                    description = null,
                    imageUrl = "https://cdn.example.com/show.jpg",
                    link = null,
                    language = null,
                    explicit = null,
                    type = null,
                    playbackSpeed = 1.3,
                    subscribedAt = 0,
                    changedAt = 0,
                ),
            )
            db.episodes().upsert(
                listOf(episode("e1", audio = "https://media.example.com/e1.mp3"), episode("e2", audio = null)),
            )
        }

    @After
    fun tearDown() = db.close()

    @Test
    fun `audio at a plain http address is asked for over https, which is all Android allows`() =
        runTest {
            db.episodes().upsert(listOf(episode("old", audio = "http://media.example.com/old.mp3")))
            assertEquals("https://media.example.com/old.mp3", repo.playable("p", "old")?.audioUrl)
        }

    private fun episode(
        guid: String,
        audio: String?,
    ) = EpisodeEntity(
        podcastId = "p",
        guid = guid,
        title = "Episode $guid",
        publishedAt = 0,
        enclosureUrl = audio,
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
    fun `a playable episode carries audio, artwork, speed and where to resume`() =
        runTest {
            val fresh = repo.playable("p", "e1")!!
            assertEquals("https://media.example.com/e1.mp3", fresh.audioUrl)
            assertEquals("https://cdn.example.com/show.jpg", fresh.artworkUrl) // the show's, as the episode has none
            assertEquals(1.3, fresh.show.playbackSpeed)
            assertEquals(0L, fresh.resumeAtSec)

            repo.saveProgress("p", "e1", positionSec = 600, durationSec = 1790, played = false)
            assertEquals(600L, repo.playable("p", "e1")!!.resumeAtSec)
            repo.saveProgress("p", "e1", positionSec = 0, durationSec = 1790, played = true)
            assertEquals(0L, repo.playable("p", "e1")!!.resumeAtSec) // a played episode starts again from the top

            assertNull(repo.playable("p", "e2")) // no audio
            assertNull(repo.playable("p", "nope"))
        }

    @Test
    fun `progress carries its change time, skips repeats and clears a removal marker`() =
        runTest {
            db.removals().upsert(RemovalEntity("progress", "p", "e1", removedAt = 1))
            repo.saveProgress("p", "e1", positionSec = 60, durationSec = null, played = false)
            val first = db.progress().get("p", "e1")!!
            assertEquals(now, first.changedAt)
            assertNull(first.durationSec) // not known yet: the player reports it once loaded
            assertTrue(db.removals().forKind("progress").isEmpty())

            now += 1000
            repo.saveProgress("p", "e1", positionSec = 60, durationSec = null, played = false)
            assertEquals(first.changedAt, db.progress().get("p", "e1")!!.changedAt) // nothing changed, nothing written

            repo.saveProgress("p", "e1", positionSec = 75, durationSec = 1790, played = false)
            assertEquals(now to 1790L, db.progress().get("p", "e1")!!.let { it.changedAt to it.durationSec })
        }

    @Test
    fun `each stretch of listening becomes one history entry`() =
        runTest {
            repo.recordListening("p", "e1", startedAtMillis = 1_000, listenedSec = 120, completed = false)
            repo.recordListening("p", "e1", startedAtMillis = 9_000, listenedSec = 300, completed = true)
            val entries = db.history().between(0, Long.MAX_VALUE)
            assertEquals(listOf(120L, 300L), entries.map { it.listenedSec })
            assertEquals(setOf("android"), entries.map { it.device }.toSet())
            assertEquals(2, entries.map { it.id }.toSet().size)
        }

    @Test
    fun `history names what it can, whether or not the show is followed`() =
        runTest {
            val hour = 3_600_000L
            repo.recordListening("p", "e1", startedAtMillis = 10 * hour, listenedSec = 120, completed = false)
            repo.recordListening("gone", "listed", startedAtMillis = 11 * hour, listenedSec = 60, completed = true)
            repo.recordListening("gone", "kept", startedAtMillis = 12 * hour, listenedSec = 30, completed = false)
            repo.recordListening("gone", "lost", startedAtMillis = 13 * hour, listenedSec = 10, completed = false)
            repo.saveProgress("p", "e1", positionSec = 600, durationSec = 1790, played = false)
            // Two playlists have it: the copy that knows the audio is the one shown, as it is the one played.
            for ((playlist, title, audio) in listOf(
                Triple("a", "Old title", null),
                Triple("b", "Listed", "https://media.example.com/l.mp3"),
            )) {
                db.playlists().upsert(PlaylistEntity(playlist, playlist, null, 0))
                db.playlists().insertItems(
                    listOf(PlaylistItemEntity(playlist, 0, "gone", "listed", title, "A show", null, audio, 5, 900)),
                )
            }
            db.saved().upsert(SavedEntity("gone", "kept", 0, 0, title = "Kept", podcastTitle = "A show"))

            val history = repo.observeHistory(limit = 10, zone = ZoneOffset.UTC).first()
            assertEquals(1, history.days.size)
            assertEquals(listOf("lost", "kept", "listed", "e1"), history.days[0].episodes.map { it.episode.guid })
            assertEquals(220L, history.days[0].listenedSec)
            assertEquals(false, history.more)
            val shown = history.episodes.mapKeys { it.key.guid }
            assertEquals(
                listOf(null, "Kept", "Listed", "Episode e1"),
                listOf("lost", "kept", "listed", "e1").map {
                    shown[it]?.title
                },
            )
            assertEquals("https://cdn.example.com/show.jpg", shown["e1"]?.podcastImageUrl)
            assertEquals(600L, shown["e1"]?.positionSec)
        }

    @Test
    fun `history reads the latest first, and whole days`() =
        runTest {
            val day = 24 * 3_600_000L
            for (index in 1..6) {
                // Two stretches a day, three days.
                repo.recordListening("p", "e1", startedAtMillis = index * day / 2, listenedSec = 60, completed = false)
            }
            val some = repo.observeHistory(limit = 4, zone = ZoneOffset.UTC).first()
            assertEquals(listOf("1970-01-04", "1970-01-03"), some.days.map { it.date.toString() })
            assertEquals(listOf(60L, 120L), some.days.map { it.listenedSec })
            assertEquals(true, some.more)
            val all = repo.observeHistory(limit = 6, zone = ZoneOffset.UTC).first()
            assertEquals(listOf(60L, 120L, 120L, 60L), all.days.map { it.listenedSec })
            assertEquals(false, all.more)
        }

    @Test
    fun `an episode is shared by its page, one of a show not followed by what a playlist keeps`() =
        runTest {
            db.episodes().upsert(
                listOf(db.episodes().get("p", "e1")!!.copy(title = "Rye", link = "https://example.com/rye")),
            )
            assertEquals(
                SharedEpisode("Rye · Show · 1:30", "https://example.com/rye#t=90"),
                repo.shared(EpisodeRef("p", "e1"), 90),
            )
            assertEquals(null, repo.shared(EpisodeRef("elsewhere", "x")))
            val saved = SavedEntity("gone", "x", savedAt = 0, changedAt = 0, title = "Kept", podcastTitle = "Old show")
            db.saved().upsert(saved)
            assertEquals(SharedEpisode("Kept · Old show", null), repo.shared(EpisodeRef("gone", "x")))
        }

    @Test
    fun `all that was heard comes with its shows, named from what is kept of one not followed`() =
        runTest {
            repo.recordListening("p", "e1", 1_000, 60, completed = false)
            repo.recordListening("gone", "x", 2_000, 90, completed = true)
            repo.recordListening("unknown", "y", 3_000, 30, completed = false)
            db.saved().upsert(SavedEntity("gone", "x", savedAt = 0, changedAt = 0, podcastTitle = "Old show"))
            val heard = repo.observeHeard().first()
            assertEquals(listOf(60L, 90L, 30L), heard.stretches.sortedBy { it.startedAt }.map { it.listenedSec })
            assertEquals(
                setOf("p" to "Show", "gone" to "Old show", "unknown" to null),
                heard.shows.values
                    .map { it.podcastId to it.title }
                    .toSet(),
            )
            assertEquals(
                listOf("p"),
                heard.shows.values
                    .filter { it.followed }
                    .map { it.podcastId },
            )
        }
}
