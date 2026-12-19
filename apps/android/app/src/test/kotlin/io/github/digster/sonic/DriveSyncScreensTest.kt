package io.github.digster.sonic

import androidx.compose.foundation.layout.Column
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import io.github.digster.sonic.core.data.sync.SyncCounts
import io.github.digster.sonic.core.data.sync.SyncIssue
import io.github.digster.sonic.core.data.sync.SyncReport
import io.github.digster.sonic.sync.SyncProblem
import io.github.digster.sonic.sync.SyncState
import io.github.digster.sonic.sync.SyncStatus
import io.github.digster.sonic.ui.home.HomeScreen
import io.github.digster.sonic.ui.home.HomeUiState
import io.github.digster.sonic.ui.onboarding.OnboardingActions
import io.github.digster.sonic.ui.onboarding.OnboardingScreen
import io.github.digster.sonic.ui.onboarding.OnboardingState
import io.github.digster.sonic.ui.onboarding.SetupStatus
import io.github.digster.sonic.ui.sync.DriveSyncActions
import io.github.digster.sonic.ui.sync.DriveSyncSection
import io.github.digster.sonic.ui.sync.FirstMergeDialog
import io.github.digster.sonic.ui.sync.driveAttention
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Settings' Google Drive section, the first-merge question, Home's card and onboarding's way in. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class DriveSyncScreensTest {
    @get:Rule
    val compose = createComposeRule()

    private class Recorder : DriveSyncActions {
        val calls = mutableListOf<String>()

        override fun connect() {
            calls += "connect"
        }

        override fun syncNow() {
            calls += "sync"
        }

        override fun disconnect() {
            calls += "disconnect"
        }

        override fun confirmFirstMerge() {
            calls += "merge"
        }

        override fun cancelFirstMerge() {
            calls += "cancel"
        }

        override fun resolve(
            issue: SyncIssue,
            accept: Boolean,
        ) {
            calls += "resolve ${issue.fileName} $accept"
        }
    }

    private val connected =
        SyncState(folderId = "f1", account = "owner@example.com", firstSyncDone = true, lastSyncAt = 0)

    private fun section(
        status: SyncStatus,
        actions: Recorder = Recorder(),
    ): Recorder {
        compose.setContent { SonicTheme { Column { DriveSyncSection(status, actions, nowMillis = { 120_000 }) } } }
        return actions
    }

    @Test
    fun `while off, the switch explains what sync does and connects`() {
        val actions = section(SyncStatus())

        compose.onNodeWithText("Sonic sees only the files it creates", substring = true).assertExists()
        compose.onNode(isToggleable()).assertIsOff().performClick()

        assertEquals(listOf("connect"), actions.calls)
    }

    @Test
    fun `when connected it names the account and the last sync, and syncs on demand`() {
        val actions = section(SyncStatus(connected))

        compose.onNode(isToggleable()).assertIsOn()
        compose.onNodeWithText("Signed in as owner@example.com").assertExists()
        compose.onNodeWithText("Last synced", substring = true).assertExists()
        compose.onNodeWithText("Sync now").performClick()

        assertEquals(listOf("sync"), actions.calls)
    }

    @Test
    fun `turning sync off asks first`() {
        val actions = section(SyncStatus(connected))

        compose.onNode(isToggleable()).performClick()
        compose.onNode(hasText("Turn off") and hasAnyAncestor(isDialog())).performClick()

        assertEquals(listOf("disconnect"), actions.calls)
    }

    @Test
    fun `a lapsed sign-in offers to sign in again`() {
        val actions = section(SyncStatus(connected.copy(problem = SyncProblem.SIGN_IN)))

        compose.onNodeWithText("Google sign-in has lapsed", substring = true).assertExists()
        compose.onNodeWithText("Sign in again").performClick()

        assertEquals(listOf("connect"), actions.calls)
    }

    @Test
    fun `an empty list from Drive can be applied or turned down`() {
        val issue = SyncIssue.EmptyLibrary(showsHere = 12)
        val actions = section(SyncStatus(connected.copy(issues = listOf(issue))))

        compose.onNodeWithText("Drive's list would unfollow all 12 shows on this phone.").assertExists()
        compose.onNodeWithText("Keep them").performClick()
        compose.onNodeWithText("Unfollow them").performClick()

        assertEquals(listOf("resolve subscriptions.json false", "resolve subscriptions.json true"), actions.calls)
    }

    @Test
    fun `an unreadable file can be replaced, and a newer one only explained`() {
        val issues = listOf(SyncIssue.Unreadable("saved.json", "syntax"), SyncIssue.Newer("playlists.json"))
        val actions = section(SyncStatus(connected.copy(issues = issues)))

        compose
            .onNodeWithText(
                "playlists.json in Drive was written by a newer version",
                substring = true,
            ).assertExists()
        compose.onNodeWithText("Replace with this phone's copy").performClick()

        assertEquals(listOf("resolve saved.json true"), actions.calls)
    }

    @Test
    fun `a connect cut short can be finished`() {
        val actions = section(SyncStatus(SyncState(folderId = "f1")))

        compose.onNodeWithText("Finish connecting").assertIsEnabled().performClick()

        assertEquals(listOf("connect"), actions.calls)
    }

    @Test
    fun `the first merge says what each side gains`() {
        val calls = mutableListOf<String>()
        val report =
            SyncReport(
                addedHere = SyncCounts(shows = 3, savedEpisodes = 1, progress = 40),
                addedToDrive = SyncCounts(),
            )
        compose.setContent { SonicTheme { FirstMergeDialog(report, { calls += "merge" }, { calls += "cancel" }) } }

        compose.onNodeWithText("Adds to this phone: 3 shows, 1 saved episode, progress for 40 episodes.").assertExists()
        compose.onNodeWithText("Adds to Drive: nothing new.").assertExists()
        compose.onNodeWithText("Merge").performClick()

        assertEquals(listOf("merge"), calls)
    }

    @Test
    fun `Home shows a card when sync needs the owner, and leads to Settings`() {
        var opened = 0
        val status = SyncStatus(connected.copy(problem = SyncProblem.SIGN_IN))
        compose.setContent {
            SonicTheme {
                HomeScreen(
                    HomeUiState(true, emptyList(), emptyList()),
                    onEpisode = {},
                    driveAttention = driveAttention(status),
                    onOpenSettings = { opened++ },
                )
            }
        }

        compose.onNodeWithText("Drive sync needs you").assertExists()
        compose.onNodeWithText("Open Settings").performClick()

        assertEquals(1, opened)
    }

    @Test
    fun `nothing for Home when sync is merely offline`() {
        var message: String? = "unset"
        compose.setContent {
            message = driveAttention(SyncStatus(connected.copy(problem = SyncProblem.OFFLINE)))
        }
        compose.waitForIdle()
        assertEquals(null, message)
    }

    @Test
    fun `onboarding offers Drive for a library from another device`() {
        var connects = 0
        val actions =
            object : OnboardingActions {
                override fun importSubscriptions() = Unit

                override fun importSavedEpisodes() = Unit

                override fun follow(address: String) = Unit

                override fun connectDrive() {
                    connects++
                }

                override fun next() = Unit

                override fun back() = Unit

                override fun allowNotifications() = Unit

                override fun allowBackground() = Unit

                override fun openSamsungSleepingApps() = Unit

                override fun finish() = Unit
            }
        compose.setContent { SonicTheme { OnboardingScreen(OnboardingState(), SetupStatus(), actions) } }

        compose.onNodeWithText("Connect Google Drive").performScrollTo().performClick()

        assertEquals(1, connects)
    }
}
