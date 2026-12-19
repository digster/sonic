package io.github.digster.sonic

import android.os.Looper
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.ViewModelStore
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.PlaylistRepository
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.ui.library.LibraryViewModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Library's imports outlive the Library screen: switching tabs clears its view
 * model, and an OPML import of many shows (each fetched over the network) must
 * still follow them all.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class LibraryImportTest {
    private lateinit var server: MockWebServer
    private lateinit var db: SonicDatabase
    private val work = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    /** Holds feed replies back until released, so the import is mid-way when the screen goes. */
    private val gate = CountDownLatch(1)

    @Before
    fun setUp() {
        server =
            MockWebServer().apply {
                dispatcher =
                    object : Dispatcher() {
                        override fun dispatch(request: RecordedRequest): MockResponse {
                            gate.await(5, TimeUnit.SECONDS)
                            val title = "Show ${request.url.encodedPath}"
                            return MockResponse
                                .Builder()
                                .body(
                                    """<?xml version="1.0"?><rss version="2.0"><channel><title>$title</title></channel></rss>""",
                                ).build()
                        }
                    }
                start()
            }
        db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
    }

    @After
    fun tearDown() {
        gate.countDown()
        work.cancel()
        db.close()
        server.close()
    }

    @Test
    fun `an import keeps going after the Library screen is gone`() {
        val store = ViewModelStore()
        val factory =
            viewModelFactory {
                initializer {
                    LibraryViewModel(
                        LibraryRepository(db, FeedFetcher(OkHttpClient()), Clock { 0 }),
                        PlaylistRepository(db),
                        work,
                    )
                }
            }
        val viewModel = ViewModelProvider.create(store, factory)[LibraryViewModel::class]
        val opml =
            """<?xml version="1.0"?><opml version="2.0"><body>
            <outline type="rss" text="A" xmlUrl="${server.url("/a.xml")}"/>
            <outline type="rss" text="B" xmlUrl="${server.url("/b.xml")}"/>
            </body></opml>"""
        viewModel.importOpml(opml.toByteArray())

        // The first feed is being fetched: now the listener switches tabs.
        server.takeRequest(5, TimeUnit.SECONDS) ?: error("the import never started")
        store.clear()
        gate.countDown()

        // Both shows end up followed, however long the rest takes.
        val deadline = System.currentTimeMillis() + 10_000
        var followed = 0
        while (System.currentTimeMillis() < deadline) {
            shadowOf(Looper.getMainLooper()).idle()
            followed = runBlocking(Dispatchers.IO) { db.podcasts().all().size }
            if (followed == 2) break
            Thread.sleep(50)
        }
        assertEquals(2, followed)
    }
}
