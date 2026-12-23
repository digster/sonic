package io.github.digster.sonic.core.data.search

import io.github.digster.sonic.core.data.BookmarkRepository
import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.SavedRepository
import io.github.digster.sonic.core.data.db.DownloadEntity
import io.github.digster.sonic.core.data.db.DownloadState
import io.github.digster.sonic.core.data.db.EpisodeEntity
import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.ProgressEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.db.TranscriptEntity
import io.github.digster.sonic.core.model.EpisodeFilter
import io.github.digster.sonic.core.model.EpisodeRef
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** Searching the library over a real database; which words match what is `EpisodeSearchTest`'s. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class LibrarySearchTest {
    private lateinit var db: SonicDatabase

    @Before
    fun setUp() =
        runTest {
            db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
            listOf("baking" to "Our Daily Bread", "news" to "The Daily").forEach { (id, title) ->
                db.podcasts().upsert(podcast(id, title))
            }
            db.episodes().upsert(
                listOf(
                    episode("baking", "rye", "Rye bread, slowly", 3_000, durationSec = 1_200),
                    episode("baking", "gone", "Bread of the past", 1_000, inFeed = false),
                    episode("news", "strike", "The bakers’ strike", 2_000, durationSec = 4_000),
                    episode("news", "undated", "Bread and circuses", null, firstSeenAt = 2_500),
                ),
            )
        }

    @After
    fun tearDown() = db.close()

    private fun podcast(
        id: String,
        title: String,
    ) = PodcastEntity(
        id = id,
        feedUrl = "https://feeds.example.com/$id.xml",
        title = title,
        author = "Wren Audio",
        description = null,
        imageUrl = null,
        link = null,
        language = null,
        explicit = null,
        type = null,
        subscribedAt = 0,
        changedAt = 0,
    )

    private fun episode(
        podcastId: String,
        guid: String,
        title: String,
        publishedAt: Long?,
        durationSec: Long? = null,
        firstSeenAt: Long = 0,
        inFeed: Boolean = true,
    ) = EpisodeEntity(
        podcastId = podcastId,
        guid = guid,
        title = title,
        publishedAt = publishedAt,
        enclosureUrl = "https://media.example.com/$guid.mp3",
        enclosureType = null,
        enclosureLength = null,
        durationSec = durationSec,
        season = null,
        episode = null,
        episodeType = null,
        explicit = null,
        link = null,
        imageUrl = null,
        description = "bread in the notes",
        chaptersUrl = null,
        firstSeenAt = firstSeenAt,
        inFeed = inFeed,
    )

    private suspend fun find(
        text: String,
        filter: EpisodeFilter = EpisodeFilter.NONE,
        until: (LibraryFound) -> Boolean = { true },
    ): LibraryFound = LibrarySearch(db).find(flowOf(LibraryQuery(text, filter))).first(until)

    @Test
    fun `episodes of every show are found, newest first, ones gone from the feed too`() =
        runTest {
            val found = find("bread")
            assertEquals(listOf("rye", "undated", "gone"), found.episodes.map { it.guid })
            assertEquals("Our Daily Bread", found.episodes.first().podcastTitle)
            assertEquals(listOf("baking"), found.shows.map { it.id })
        }

    @Test
    fun `a show is found by its author, and nothing typed finds nothing`() =
        runTest {
            assertEquals(setOf("baking", "news"), find("wren").shows.map { it.id }.toSet())
            assertTrue(find("  ").isEmpty)
        }

    @Test
    fun `filters read what is played, saved and on the device`() =
        runTest {
            db.progress().upsert(
                ProgressEntity("baking", "rye", positionSec = 60, durationSec = null, played = false, changedAt = 1),
            )
            SavedRepository(db, Clock { 1 }).setSaved(EpisodeRef("news", "undated"), true)
            db.downloads().upsert(download("gone", DownloadState.DONE))
            db.downloads().upsert(download("rye", DownloadState.DOWNLOADING))

            suspend fun guids(filter: EpisodeFilter) = find("bread", filter).episodes.map { it.guid }
            assertEquals(listOf("rye"), guids(EpisodeFilter(EpisodeFilter.Listened.IN_PROGRESS)))
            assertEquals(listOf("undated", "gone"), guids(EpisodeFilter(EpisodeFilter.Listened.UNPLAYED)))
            assertEquals(listOf("undated"), guids(EpisodeFilter(saved = true)))
            assertEquals(listOf("gone"), guids(EpisodeFilter(downloaded = true)))
            assertEquals(listOf("rye"), guids(EpisodeFilter(length = EpisodeFilter.Length.SHORT)))
        }

    @Test
    fun `moments come from notes and from transcripts on the device`() =
        runTest {
            val bookmarks = BookmarkRepository(db, Clock { 5 })
            bookmarks.add(EpisodeRef("news", "strike"), 90, "How sourdough rises")
            bookmarks.add(EpisodeRef("news", "strike"), 95, "Something else")
            db.transcripts().upsert(
                TranscriptEntity(
                    "baking",
                    "rye",
                    "https://example.com/rye.vtt",
                    """[{"s":0,"t":"Hello."},{"s":4000,"w":"Ada","t":"Sourdough, then."},{"s":9000,"t":"More sourdough."}]""",
                ),
            )
            val found = find("sourdough") { it.transcripts.isNotEmpty() }
            assertEquals(listOf("How sourdough rises"), found.bookmarks.map { it.note })
            val moment = found.transcripts.single()
            assertEquals(Triple(1, 2, 4_000L), Triple(moment.index, moment.count, moment.paragraph.startMs))
            assertEquals("Rye bread, slowly" to "Our Daily Bread", moment.title to moment.podcastTitle)
            assertTrue(found.episodes.isEmpty())
        }

    private fun download(
        guid: String,
        state: DownloadState,
    ) = DownloadEntity("baking", guid, "https://media.example.com/$guid.mp3", "$guid.mp3", state, requestedAt = 0)
}
