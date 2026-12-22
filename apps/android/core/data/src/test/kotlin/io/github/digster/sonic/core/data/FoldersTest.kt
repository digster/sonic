package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.PodcastEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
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

/** Folders: a name on each show, so moving is a change of the subscription. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class FoldersTest {
    private lateinit var db: SonicDatabase
    private lateinit var library: LibraryRepository
    private var now = 1_000L

    @Before
    fun setUp() {
        db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
        library = LibraryRepository(db, FeedFetcher(), Clock { now })
    }

    @After
    fun tearDown() = db.close()

    private suspend fun follow(
        id: String,
        folder: String? = null,
    ) = db.podcasts().upsert(
        PodcastEntity(
            id = id,
            feedUrl = "https://feeds.example.com/$id",
            title = "Show $id",
            author = null,
            description = null,
            imageUrl = null,
            link = null,
            language = null,
            explicit = null,
            type = null,
            folder = folder,
            subscribedAt = 1,
            changedAt = 1,
        ),
    )

    /** Each show's folder, by id. */
    private suspend fun folders(): Map<String, String?> = db.podcasts().all().associate { it.id to it.folder }

    /** The shows stamped as changed at [now]. */
    private suspend fun changed(): Set<String> =
        db
            .podcasts()
            .all()
            .filter { it.changedAt == now }
            .map { it.id }
            .toSet()

    @Test
    fun `moving shows stamps the ones that move, and no others`() =
        runTest {
            follow("a", "News")
            follow("b")
            follow("c")
            assertEquals("News", library.moveToFolder(listOf("a", "b"), "news "))
            assertEquals(mapOf("a" to "News", "b" to "News", "c" to null), folders())
            assertEquals(setOf("b"), changed())
            now += 1
            assertNull(library.moveToFolder(listOf("a", "c"), null))
            assertEquals(mapOf("a" to null, "b" to "News", "c" to null), folders())
            assertEquals(setOf("a"), changed())
        }

    @Test
    fun `a name that is none moves nothing`() =
        runTest {
            follow("a", "News")
            assertNull(library.moveToFolder(listOf("a"), "  "))
            assertNull(library.saveFolder("News", "", emptySet()))
            assertEquals(mapOf<String, String?>("a" to "News"), folders())
        }

    @Test
    fun `a folder is saved with exactly its shows`() =
        runTest {
            follow("a", "News")
            follow("b", "News")
            follow("c")
            follow("d", "Science")
            assertEquals("Daily news", library.saveFolder("News", "Daily  news", setOf("b", "c")))
            assertEquals(mapOf("a" to null, "b" to "Daily news", "c" to "Daily news", "d" to "Science"), folders())
        }

    @Test
    fun `a new folder leaves shows that are in none where they are`() =
        runTest {
            follow("a")
            follow("b", "Science")
            library.saveFolder(null, "News", setOf("b"))
            assertEquals(mapOf("a" to null, "b" to "News"), folders())
            assertEquals(setOf("b"), changed())
        }

    @Test
    fun `renaming can change the case alone, and to another folder's name joins it`() =
        runTest {
            follow("a", "news")
            follow("b", "Science")
            assertEquals("News", library.saveFolder("news", "News", setOf("a")))
            assertEquals("Science", library.saveFolder("News", "science", setOf("a")))
            assertEquals(mapOf<String, String?>("a" to "Science", "b" to "Science"), folders())
        }

    @Test
    fun `removing a folder keeps its shows`() =
        runTest {
            follow("a", "News")
            follow("b", "Science")
            library.removeFolder("News")
            assertEquals(mapOf("a" to null, "b" to "Science"), folders())
            assertEquals(setOf("a"), changed())
        }
}
