package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** Bookmarks: what making, changing and removing one writes, and what is left when its show goes. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class BookmarkRepositoryTest {
    private lateinit var db: SonicDatabase
    private var now = 1_000L
    private lateinit var bookmarks: BookmarkRepository
    private val ref = EpisodeRef("p", "e1")

    @Before
    fun setUp() =
        runTest {
            db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
            bookmarks = BookmarkRepository(db, Clock { now })
            db.podcasts().upsert(
                PodcastEntity(
                    id = "p",
                    feedUrl = "https://feeds.example.com/p.xml",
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
            db.episodes().upsert(
                listOf(
                    EpisodeEntity(
                        podcastId = "p",
                        guid = "e1",
                        title = "Episode",
                        publishedAt = 5,
                        enclosureUrl = "https://media.example.com/e1.mp3",
                        enclosureType = null,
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
                    ),
                ),
            )
        }

    @After
    fun tearDown() = db.close()

    @Test
    fun `an episode's bookmarks come from its start to its end, however many at one second`() =
        runTest {
            bookmarks.add(ref, 90, "later")
            now++
            bookmarks.add(ref, 30, "  first \n")
            now++
            bookmarks.add(ref, 30, "second")
            bookmarks.add(EpisodeRef("p", "other"), 1)
            assertEquals(listOf("first", "second", "later"), bookmarks.observe(ref).first().map { it.note })
        }

    @Test
    fun `a note is changed, taken away, and left alone when it is the same`() =
        runTest {
            val id = bookmarks.add(ref, 30, "Wire")
            now = 2_000
            bookmarks.setNote(id, " Wire ")
            assertEquals(1_000L, db.bookmarks().get(id)!!.changedAt)
            bookmarks.setNote(id, "Bent wire")
            assertEquals("Bent wire" to 2_000L, db.bookmarks().get(id)!!.let { it.note to it.changedAt })
            assertEquals(1_000L, db.bookmarks().get(id)!!.createdAt)
            bookmarks.setNote(id, " ")
            assertNull(db.bookmarks().get(id)!!.note)
        }

    @Test
    fun `a removed bookmark leaves a marker, and one that is gone leaves none`() =
        runTest {
            val id = bookmarks.add(ref, 30)
            now = 2_000
            bookmarks.remove(id)
            bookmarks.remove("not there")
            assertNull(db.bookmarks().get(id))
            assertEquals(listOf(id to 2_000L), db.removals().forKind("bookmarks").map { it.key1 to it.removedAt })
        }

    @Test
    fun `once its show is unfollowed a bookmark still names its episode, which still plays`() =
        runTest {
            bookmarks.add(ref, 30)
            LibraryRepository(db, FeedFetcher(), Clock { now }).unsubscribe("p")
            val row = bookmarks.observeAll().first().single()
            assertEquals("Episode" to "Show", row.title to row.podcastTitle)
            val playable = ListeningRepository(db, Clock { now }).playable("p", "e1")!!
            assertEquals("https://media.example.com/e1.mp3", playable.audioUrl)
        }

    @Test
    fun `a note longer than the format takes is cut, by characters and not by halves of one`() {
        val long = "\uD83C\uDFA7".repeat(BookmarkRepository.MAX_NOTE_LENGTH + 5)
        val cut = BookmarkRepository.cleanNote(long)!!
        assertEquals(BookmarkRepository.MAX_NOTE_LENGTH, cut.codePointCount(0, cut.length))
        assertEquals(cut.length, 2 * BookmarkRepository.MAX_NOTE_LENGTH)
    }
}
