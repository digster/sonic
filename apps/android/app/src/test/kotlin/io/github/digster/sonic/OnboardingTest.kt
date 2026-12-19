package io.github.digster.sonic

import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import io.github.digster.sonic.core.data.Clock
import io.github.digster.sonic.core.data.ImportResult
import io.github.digster.sonic.core.data.LibraryRepository
import io.github.digster.sonic.core.data.PlaylistImportResult
import io.github.digster.sonic.core.data.PlaylistRepository
import io.github.digster.sonic.core.data.db.SonicDatabase
import io.github.digster.sonic.core.data.network.FeedFetcher
import io.github.digster.sonic.settings.SettingsRepository
import io.github.digster.sonic.ui.onboarding.FollowOutcome
import io.github.digster.sonic.ui.onboarding.ImportOutcome
import io.github.digster.sonic.ui.onboarding.OnboardingActions
import io.github.digster.sonic.ui.onboarding.OnboardingScreen
import io.github.digster.sonic.ui.onboarding.OnboardingState
import io.github.digster.sonic.ui.onboarding.OnboardingStep
import io.github.digster.sonic.ui.onboarding.OnboardingViewModel
import io.github.digster.sonic.ui.onboarding.SetupStatus
import io.github.digster.sonic.ui.theme.SonicTheme
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import mockwebserver3.Dispatcher
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.RecordedRequest
import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** The first run: its two steps on screen, and its imports against real repositories. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class OnboardingTest {
    @get:Rule
    val compose = createComposeRule()

    @get:Rule
    val folder = TemporaryFolder()

    private class Recorder : OnboardingActions {
        val calls = mutableListOf<String>()

        override fun importSubscriptions() {
            calls += "subscriptions"
        }

        override fun importSavedEpisodes() {
            calls += "saved"
        }

        override fun follow(address: String) {
            calls += "follow $address"
        }

        override fun next() {
            calls += "next"
        }

        override fun back() {
            calls += "back"
        }

        override fun allowNotifications() {
            calls += "notifications"
        }

        override fun allowBackground() {
            calls += "background"
        }

        override fun openSamsungSleepingApps() {
            calls += "samsung"
        }

        override fun finish() {
            calls += "finish"
        }
    }

    private fun show(
        state: OnboardingState,
        setup: SetupStatus = SetupStatus(),
    ): Recorder {
        val actions = Recorder()
        compose.setContent { SonicTheme(dynamicColor = false) { OnboardingScreen(state, setup, actions) } }
        return actions
    }

    @Test
    fun `the first step offers every way to bring shows in`() {
        val actions = show(OnboardingState())
        compose.onNodeWithText("Welcome to Sonic").assertIsDisplayed()
        compose.onNodeWithText("Step 1 of 2").assertIsDisplayed()
        compose.onNodeWithText("Import subscriptions").performClick()
        compose.onNodeWithText("Import saved episodes").performScrollTo().performClick()
        compose.onNodeWithText("Feed address").performScrollTo().performTextInput("example.com/rss")
        compose.onNodeWithText("Follow").performScrollTo().performClick()
        compose.onNodeWithText("Continue").performClick()
        assertEquals(listOf("subscriptions", "saved", "follow example.com/rss", "next"), actions.calls)
    }

    @Test
    fun `each import says what it did, under its own button`() {
        show(
            OnboardingState(
                subscriptions = ImportOutcome.Subscriptions(ImportResult(12, 1, listOf("Gone" to "HTTP 404"))),
                playlists = ImportOutcome.Playlists(PlaylistImportResult.Rejected("not a playlists file")),
                follow = FollowOutcome.Followed("Harbour Lights"),
            ),
        )
        compose.onNodeWithText("Followed 12, already following 1, failed 1.").assertIsDisplayed()
        compose.onNodeWithText("That file isn't a playlist file Sonic can read").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Following Harbour Lights").performScrollTo().assertIsDisplayed()
    }

    @Test
    fun `an import on its way shows progress and cannot be started twice`() {
        show(OnboardingState(subscriptions = ImportOutcome.Working))
        compose.onNodeWithText("Importing…").assertIsDisplayed()
        compose.onNodeWithText("Import subscriptions").assertIsNotEnabled()
    }

    @Test
    fun `the second step asks for what is missing and ticks what is done`() {
        val actions =
            show(
                OnboardingState(step = OnboardingStep.STAY_UP_TO_DATE),
                SetupStatus(notificationsAllowed = true, backgroundUnrestricted = false, samsungSleepingApps = true),
            )
        compose.onNodeWithText("Keep new episodes coming").assertIsDisplayed()
        compose.onNodeWithText("Done").assertIsDisplayed() // notifications are already allowed
        compose.onNodeWithText("Allow").performClick() // background activity
        compose.onNodeWithText("Open the list").performClick()
        compose.onNodeWithText("Back").performClick()
        compose.onNodeWithText("Start listening").performClick()
        assertEquals(listOf("background", "samsung", "back", "finish"), actions.calls)
    }

    @Test
    fun `without Samsung's lists there is no Samsung row`() {
        show(OnboardingState(step = OnboardingStep.STAY_UP_TO_DATE), SetupStatus(samsungSleepingApps = false))
        compose.onNodeWithText("Never sleeping apps (Samsung)").assertDoesNotExist()
    }

    @Test
    fun `imports and following go to the library, and report back`() =
        runBlocking {
            val server = MockWebServer()
            server.dispatcher =
                object : Dispatcher() {
                    override fun dispatch(request: RecordedRequest): MockResponse =
                        when (request.url.encodedPath) {
                            "/a.xml", "/b.xml" -> {
                                val title = "Show ${request.url.encodedPath}"
                                MockResponse
                                    .Builder()
                                    .body(
                                        """<?xml version="1.0"?><rss version="2.0"><channel><title>$title</title></channel></rss>""",
                                    ).build()
                            }

                            else -> {
                                MockResponse.Builder().code(404).build()
                            }
                        }
                }
            server.start()
            val db = SonicDatabase.inMemory(RuntimeEnvironment.getApplication())
            val work = CoroutineScope(SupervisorJob() + Dispatchers.IO)
            val library = LibraryRepository(db, FeedFetcher(OkHttpClient()), Clock { 0 })
            val viewModel = OnboardingViewModel(library, PlaylistRepository(db), work)
            try {
                val opml =
                    """<?xml version="1.0"?><opml version="2.0"><body>
                    <outline type="rss" text="A" xmlUrl="${server.url("/a.xml")}"/>
                    <outline type="rss" text="B" xmlUrl="${server.url("/b.xml")}"/>
                    <outline type="rss" text="Gone" xmlUrl="${server.url("/gone.xml")}"/>
                    </body></opml>"""
                viewModel.importSubscriptions(opml.toByteArray())
                val subscriptions = awaitOutcome { viewModel.state.value.subscriptions }
                val result = (subscriptions as ImportOutcome.Subscriptions).result
                assertEquals(2, result.subscribed)
                assertEquals(1, result.failed.size)

                viewModel.importSubscriptions("not opml".toByteArray())
                assertEquals(ImportOutcome.Unreadable, awaitOutcome { viewModel.state.value.subscriptions })

                viewModel.importPlaylists("{}".toByteArray())
                val playlists = awaitOutcome { viewModel.state.value.playlists }
                assertTrue((playlists as ImportOutcome.Playlists).result is PlaylistImportResult.Rejected)

                viewModel.follow(server.url("/a.xml").toString())
                withTimeout(5_000) { while (viewModel.state.value.follow !is FollowOutcome.Failed) delay(20) }
                assertEquals(
                    "You already follow this show.",
                    (viewModel.state.value.follow as FollowOutcome.Failed).reason,
                )

                viewModel.next()
                assertEquals(OnboardingStep.STAY_UP_TO_DATE, viewModel.state.value.step)
            } finally {
                work.cancel()
                db.close()
                server.close()
            }
        }

    /** Waits for an import's outcome to settle (no longer working). */
    private suspend fun awaitOutcome(read: () -> ImportOutcome?): ImportOutcome =
        withTimeout(5_000) {
            var outcome = read()
            while (outcome == null || outcome == ImportOutcome.Working) {
                delay(20)
                outcome = read()
            }
            outcome
        }

    @Test
    fun `the first run is not done until finished`() =
        runBlocking {
            val settings = SettingsRepository(PreferenceDataStoreFactory.create { folder.newFile("s.preferences_pb") })
            assertFalse(settings.onboardingDone.first())
            settings.setOnboardingDone()
            assertTrue(settings.onboardingDone.first())
        }
}
