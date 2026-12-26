package io.github.digster.sonic

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isFocused
import androidx.compose.ui.test.isPopup
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextInput
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import io.github.digster.sonic.core.data.LastHeard
import io.github.digster.sonic.core.data.db.PlaylistSummary
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.model.LibraryOrder
import io.github.digster.sonic.core.model.LibrarySort
import io.github.digster.sonic.core.model.ListeningStretch
import io.github.digster.sonic.settings.SettingsRepository
import io.github.digster.sonic.ui.library.AddShowState
import io.github.digster.sonic.ui.library.LibraryListing
import io.github.digster.sonic.ui.library.LibraryScreen
import io.github.digster.sonic.ui.library.ShelfItem
import io.github.digster.sonic.ui.library.ShelvedShows
import io.github.digster.sonic.ui.library.lastStarted
import io.github.digster.sonic.ui.library.libraryListings
import io.github.digster.sonic.ui.theme.SonicTheme
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Library in the order chosen. The rule itself is tested in :core:model (`LibrarySortTest`). */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class LibrarySortingTest {
    @get:Rule
    val compose = createComposeRule()

    @get:Rule
    val folder = TemporaryFolder()

    private val recents = LibrarySort()
    private val added = LibrarySort(LibraryOrder.ADDED)
    private val updated = LibrarySort(LibraryOrder.UPDATED)
    private val alphabetical = LibrarySort(LibraryOrder.ALPHABETICAL)

    /** `changedAt` is no use of a show: moving one to a folder changes it. */
    private fun show(
        id: String,
        added: Long,
        folder: String? = null,
    ) = podcast.copy(id = id, title = "Show $id", subscribedAt = added, changedAt = 9_999, folder = folder)

    @Test
    fun `shows are listed by when they were heard, followed, updated, or by title`() {
        val shows = listOf(show("a", 10), show("b", 30), show("c", 20))
        val heard = LastHeard(shows = mapOf("a" to 25))
        // The last one has no episodes.
        val updates = mapOf("a" to 70L, "c" to 80L)

        fun listed(sort: LibrarySort) = LibraryListing(sort, heard, updates).shows(shows).map { it.id }
        assertEquals(listOf("b", "a", "c"), listed(recents))
        assertEquals(listOf("b", "c", "a"), listed(added))
        assertEquals(listOf("a", "c", "b"), listed(added.copy(reversed = true)))
        assertEquals(listOf("c", "a", "b"), listed(updated))
        assertEquals(listOf("a", "c", "b"), listed(updated.copy(reversed = true)))
        assertEquals(listOf("a", "b", "c"), listed(alphabetical))
    }

    @Test
    fun `changing a playlist counts as using it, and one without a date of its own is last`() {
        val playlists =
            listOf(
                PlaylistSummary("1", "Morning", null, 1, createdAt = 10, changedAt = 500),
                PlaylistSummary("2", "Long drives", null, 1, createdAt = 30, changedAt = 30),
                PlaylistSummary("3", "Evening", null, 1, createdAt = null, changedAt = 100),
            )
        // The first was heard longer ago than its last change.
        val heard = LastHeard(playlists = mapOf("2" to 400, "1" to 50))

        fun listed(sort: LibrarySort) = LibraryListing(sort, heard).playlists(playlists).map { it.id }
        assertEquals(listOf("1", "2", "3"), listed(recents))
        assertEquals(listOf("2", "1", "3"), listed(added))
        // By its last change alone, however lately it was heard.
        assertEquals(listOf("1", "3", "2"), listed(updated))
        assertEquals(listOf("3", "2", "1"), listed(alphabetical))
    }

    @Test
    fun `folders are listed among the shows, each as recent as the latest of its shows`() {
        val shows =
            ShelvedShows.of(
                listOf(
                    show("a", 10, "Tech"),
                    show("b", 20, "Tech"),
                    show("c", 15, "News"),
                    show("d", 90),
                    show("e", 5),
                ),
            )

        val heard = LastHeard(shows = mapOf("a" to 50))
        val updates = mapOf("b" to 7L, "a" to 3L, "c" to 9L, "e" to 8L)

        fun listed(sort: LibrarySort) =
            LibraryListing(sort, heard, updates).shelved(shows).map { item ->
                when (item) {
                    is ShelfItem.Folder -> "${item.folder.name}: ${item.folder.shows.joinToString("") { it.id }}"
                    is ShelfItem.Show -> item.show.id
                }
            }
        assertEquals(listOf("d", "Tech: ab", "News: c", "e"), listed(recents))
        assertEquals(listOf("d", "Tech: ba", "News: c", "e"), listed(added))
        assertEquals(listOf("News: c", "e", "Tech: ba", "d"), listed(updated))
        assertEquals(listOf("e", "News: c", "Tech: ba", "d"), listed(recents.copy(reversed = true)))
        assertEquals(listOf("News: c", "d", "e", "Tech: ab"), listed(alphabetical))
    }

    @Test
    fun `an episode counts from when it begins to play, and still does once it is paused`() =
        runTest {
            val (a, b) = EpisodeRef("a", "1") to EpisodeRef("b", "1")
            var now = 0L
            val started = lastStarted(flowOf(null, a, a, null, b, null)) { ++now }.toList()
            assertEquals(
                listOf(null, ListeningStretch(a, 1, 0, false), ListeningStretch(b, 2, 0, false)),
                started,
            )
        }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `the episodes are only looked through for the order that goes by them`() =
        runTest {
            val sort = MutableStateFlow(recents)
            val updates = MutableSharedFlow<Map<String, Long>>()
            val listings = mutableListOf<LibraryListing>()
            backgroundScope.launch(UnconfinedTestDispatcher(testScheduler)) {
                libraryListings(sort, flowOf(LastHeard()), updates).toList(listings)
            }
            assertEquals(listOf(LibraryListing(recents)), listings)
            assertEquals(0, updates.subscriptionCount.value)

            // What was listed stays until they are there: the shows would trade places twice.
            sort.value = updated
            assertEquals(1, updates.subscriptionCount.value)
            assertEquals(1, listings.size)
            updates.emit(mapOf("a" to 5L))
            assertEquals(LibraryListing(updated, lastUpdated = mapOf("a" to 5L)), listings.last())

            sort.value = alphabetical
            assertEquals(LibraryListing(alphabetical), listings.last())
            assertEquals(0, updates.subscriptionCount.value)
        }

    @Test
    fun `it is recents until another is chosen, which is kept`() =
        runTest {
            val store = PreferenceDataStoreFactory.create { folder.newFile("s.preferences_pb") }
            val settings = SettingsRepository(store)
            assertEquals(recents, settings.librarySort.first())
            settings.setLibrarySort(added.copy(reversed = true))
            assertEquals(added.copy(reversed = true), settings.librarySort.first())
        }

    /** Library over two shows and two playlists; the listing changes as the menu says. */
    private fun library(): () -> LibrarySort {
        var listing by mutableStateOf(LibraryListing(lastHeard = LastHeard(shows = mapOf("b" to 50))))
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                LibraryScreen(
                    podcasts = listOf(show("a", 10), show("b", 5), show("c", 20, "Talks")),
                    refreshing = false,
                    addShow = AddShowState(),
                    onRefresh = {},
                    onOpenShow = {},
                    onOpenAddShow = {},
                    onCloseAddShow = {},
                    onSubscribe = {},
                    onImportOpml = {},
                    playlists =
                        listOf(
                            PlaylistSummary("1", "Commute", null, 1, createdAt = 10, changedAt = 10),
                            PlaylistSummary("2", "Evening", null, 1, createdAt = 20, changedAt = 20),
                        ),
                    onOpenPlaylist = {},
                    onCreatePlaylist = {},
                    onImportPlaylists = {},
                    listing = listing,
                    onSort = { listing = listing.copy(sort = it) },
                )
            }
        }
        return { listing.sort }
    }

    private fun assertInOrder(
        first: String,
        second: String,
    ) {
        val (a, b) = listOf(first, second).map { compose.onNodeWithText(it).getUnclippedBoundsInRoot() }
        assertTrue("$first is not before $second", a.top < b.top || (a.top == b.top && a.left < b.left))
    }

    /** An order in the open menu; the row below has the chosen one's name too. */
    private fun choice(name: String) = compose.onNode(hasText(name) and hasAnyAncestor(isPopup()))

    @Test
    fun `the row says the order, and its menu changes it and turns it round`() {
        val sort = library()
        assertInOrder("Show b", "Talks")
        assertInOrder("Talks", "Show a")
        compose.onNodeWithContentDescription("Latest first").assertIsDisplayed()

        compose.onNodeWithText("Recents").performClick()
        compose.onNodeWithText("Sort by").assertIsDisplayed()
        choice("Recents").assertIsSelected()
        choice("Recently updated").assertIsNotSelected()
        choice("Alphabetical").assertIsNotSelected().performClick()
        assertEquals(alphabetical, sort())
        compose.onNodeWithText("Sort by").assertDoesNotExist()
        compose.onNodeWithContentDescription("A to Z").assertIsDisplayed()
        assertInOrder("Show a", "Show b")
        assertInOrder("Show b", "Talks")

        compose.onNodeWithText("Alphabetical").performClick()
        choice("Alphabetical").performClick()
        assertEquals(alphabetical.copy(reversed = true), sort())
        compose.onNodeWithContentDescription("Z to A").assertIsDisplayed()
        assertInOrder("Show b", "Show a")
    }

    @Test
    fun `playlists have the same order, saved episodes their own, and a search no row`() {
        library()
        compose.onNodeWithText("Playlists").performClick()
        assertInOrder("Evening", "Commute")
        compose.onNodeWithText("Recents").performClick()
        choice("Alphabetical").performClick()
        assertInOrder("Commute", "Evening")

        compose.onNodeWithText("Saved").performClick()
        compose.onNodeWithText("Alphabetical").assertDoesNotExist()

        compose.onNodeWithText("Shows").performClick()
        compose.onNodeWithText("Alphabetical").assertIsDisplayed()
        compose.onNodeWithContentDescription("Search your library").performClick()
        compose.onNode(hasSetTextAction() and isFocused()).performTextInput("show")
        compose.onNodeWithText("Alphabetical").assertDoesNotExist()
        assertInOrder("Show a", "Show b")
    }
}
