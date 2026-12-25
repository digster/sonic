package io.github.digster.sonic.core.data

import io.github.digster.sonic.core.data.db.HistoryEntity
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.ListeningStretch
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOf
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

/** What "recents" goes by. The same cases as the Mac's `LastHeardTests`. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class LastHeardTest {
    private lateinit var db: SonicDatabase
    private lateinit var listening: ListeningRepository
    private lateinit var playlists: PlaylistRepository

    private val a = EpisodeRef("a", "1")
    private val b = EpisodeRef("b", "1")

    @Before
    fun setUp() {
        db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
        listening = ListeningRepository(db)
        playlists = PlaylistRepository(db)
    }

    @After
    fun tearDown() = db.close()

    private suspend fun hear(
        ref: EpisodeRef,
        at: Long,
    ) = db.history().insert(HistoryEntity("${ref.podcastId}-${ref.guid}-$at", ref.podcastId, ref.guid, at, 60))

    private suspend fun playlist(
        name: String,
        vararg refs: EpisodeRef,
    ): String {
        val id = playlists.create(name)
        refs.forEach { playlists.add(id, it) }
        return id
    }

    private suspend fun lastHeard(started: ListeningStretch? = null) =
        listening.observeLastHeard(flowOf(started)).first()

    @Test
    fun `a show and a playlist were heard when an episode of theirs was last begun`() =
        runTest {
            val both = playlist("Both", a, b)
            val one = playlist("One", a)
            val unheard = playlist("Unheard", EpisodeRef("a", "2"))
            assertEquals(LastHeard(), lastHeard())
            hear(a, at = 300)
            hear(a, at = 100)
            hear(b, at = 400)

            val heard = lastHeard()
            assertEquals(mapOf("a" to 300L, "b" to 400L), heard.shows)
            // Not by its show: another episode of it was heard.
            assertEquals(mapOf(both to 400L, one to 300L), heard.playlists)
            assertNull(heard.playlists[unheard])
        }

    @Test
    fun `the episode that began last counts before the history has it, and not over what came later`() =
        runTest {
            val commute = playlist("Commute", a)
            hear(b, at = 400)
            val started = ListeningStretch(a, startedAt = 500, listenedSec = 0, completed = false)
            assertEquals(LastHeard(mapOf("a" to 500, "b" to 400), mapOf(commute to 500)), lastHeard(started))
            // Paused at noon here, then heard on the Mac.
            hear(a, at = 900)
            assertEquals(900L, lastHeard(started).shows["a"])
            assertEquals(900L, lastHeard(started).playlists[commute])
        }

    @Test
    fun `a playlist's summary has its dates`() =
        runTest {
            playlist("Commute", a)
            val summary = playlists.observeAll().first().single()
            val stored = db.playlists().allPlaylists().single()
            assertEquals(stored.createdAt, summary.createdAt)
            assertEquals(stored.changedAt, summary.changedAt)
        }
}
