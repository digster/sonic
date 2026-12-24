package io.github.digster.sonic

import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isToggleable
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import io.github.digster.sonic.core.data.db.DownloadEntity
import io.github.digster.sonic.core.data.db.DownloadRow
import io.github.digster.sonic.core.data.db.DownloadState
import io.github.digster.sonic.core.data.download.AutoDownload
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.playback.SoundSettings
import io.github.digster.sonic.settings.Settings
import io.github.digster.sonic.ui.downloads.DownloadsScreen
import io.github.digster.sonic.ui.episode.EpisodeActionHandler
import io.github.digster.sonic.ui.episode.EpisodeActionsSheet
import io.github.digster.sonic.ui.episode.EpisodeTarget
import io.github.digster.sonic.ui.settings.SettingsActions
import io.github.digster.sonic.ui.settings.SettingsScreen
import io.github.digster.sonic.ui.settings.SettingsStatus
import io.github.digster.sonic.ui.theme.Look
import io.github.digster.sonic.ui.theme.SonicTheme
import io.github.digster.sonic.ui.theme.ThemeChoice
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The Downloads tab, the Settings screen and the sheet's download action. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp") // a phone's screen, so every row is on it
class DownloadScreensTest {
    @get:Rule
    val compose = createComposeRule()

    private fun row(
        guid: String,
        state: DownloadState,
        done: Long = 0,
        total: Long? = null,
        error: String? = null,
    ) = DownloadRow(
        podcast.id,
        guid,
        state,
        done,
        total,
        error,
        "Episode $guid",
        "Harbour Lights",
        null,
        2640,
        null,
        false,
    )

    @Test
    fun `downloads say where each one stands`() {
        var opened: DownloadRow? = null
        val rows =
            listOf(
                row("done", DownloadState.DONE, done = 48_000_000),
                row("running", DownloadState.DOWNLOADING, done = 25, total = 100),
                row("waiting", DownloadState.QUEUED),
                row("broken", DownloadState.FAILED, error = "HTTP 404"),
            )
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                DownloadsScreen(rows, bytesOnDisk = 48_000_000, wifiOnly = true, onOpen = {}, onMore = { opened = it })
            }
        }
        compose.onNodeWithText("On this phone: 48 MB").assertIsDisplayed()
        compose.onNodeWithText("48 MB", substring = false).assertIsDisplayed()
        compose.onNodeWithText("Downloading, 25%", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Waiting for Wi-Fi", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Download failed: HTTP 404", substring = true).assertIsDisplayed()
        // Rows keep their order: the failed one is the fourth.
        compose.onAllNodesWithContentDescription("Episode actions")[3].performClick()
        assertEquals("broken", opened?.guid)
    }

    @Test
    fun `no downloads explains how to get some`() {
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                DownloadsScreen(emptyList(), bytesOnDisk = 0, wifiOnly = true, onOpen = {}, onMore = {})
            }
        }
        compose.onNodeWithText("Nothing downloaded", substring = true).assertIsDisplayed()
    }

    @Test
    fun `settings show the current choices and change them`() {
        val calls = mutableListOf<String>()
        val actions =
            object : SettingsActions {
                override fun setRefreshInterval(minutes: Int) {
                    calls += "interval=$minutes"
                }

                override fun refreshNow() = Unit

                override fun setKeepAwake(on: Boolean) = Unit

                override fun openSamsungSleepingApps() = Unit

                override fun setSkipBack(seconds: Int) = Unit

                override fun setSkipForward(seconds: Int) = Unit

                override fun setSound(sound: SoundSettings) = Unit

                override fun setSkipAds(value: Boolean) = Unit

                override fun setLook(look: Look) {
                    calls += "look=$look"
                }

                override fun setNotifyNewEpisodes(value: Boolean) {
                    calls += "notify=$value"
                }

                override fun allowNotifications() {
                    calls += "allow"
                }

                override fun setWifiOnly(value: Boolean) {
                    calls += "wifi=$value"
                }

                override fun setAutoDownload(value: AutoDownload) {
                    calls += "auto=${value.value}"
                }

                override fun setRemoveAfterPlaying(value: Boolean) {
                    calls += "remove=$value"
                }
            }
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                SettingsScreen(
                    settings = Settings(removeAfterPlaying = false),
                    status = SettingsStatus(),
                    version = "0.1.0",
                    actions = actions,
                    onBack = {},
                )
            }
        }
        compose.onNode(isToggleable() and hasText("Download on Wi-Fi only", substring = true)).assertIsOn()
        compose.onNode(isToggleable() and hasText("Remove after playing", substring = true)).assertIsOff()
        compose.onNodeWithText("Off").assertIsSelected()
        compose.onNodeWithText("Wallpaper").assertIsSelected()
        compose.onNodeWithText("Version 0.1.0").performScrollTo().assertIsDisplayed()

        compose.onNodeWithText("Download on Wi-Fi only").performScrollTo().performClick()
        compose.onNodeWithText("Newest").performScrollTo().performClick()
        compose.onNodeWithText("Remove after playing").performScrollTo().performClick()
        // Up to the section first: a theme's own scrolling is only sideways.
        compose.onNodeWithText("Appearance").performScrollTo()
        compose.onNodeWithText("Moss").performScrollTo().performClick()
        compose.onNodeWithText("True black").performScrollTo().performClick()
        assertEquals(
            listOf(
                "wifi=false",
                "auto=latest",
                "remove=true",
                "look=${Look(ThemeChoice.MOSS)}",
                "look=${Look(trueBlack = true)}",
            ),
            calls,
        )
    }

    @Test
    fun `the sheet offers Download, Cancel or Remove by the download's state`() {
        val calls = mutableListOf<String>()
        val handler =
            object : EpisodeActionHandler {
                override fun share(
                    ref: EpisodeRef,
                    positionSec: Long?,
                ) {
                    calls += "share ${ref.guid}"
                }

                override fun play(ref: EpisodeRef) = Unit

                override fun playNext(ref: EpisodeRef) = Unit

                override fun playLast(ref: EpisodeRef) = Unit

                override fun setPlayed(
                    ref: EpisodeRef,
                    played: Boolean,
                ) = Unit

                override fun addToPlaylist(target: EpisodeTarget) = Unit

                override fun download(ref: EpisodeRef) {
                    calls += "download"
                }

                override fun removeDownload(ref: EpisodeRef) {
                    calls += "remove"
                }

                override fun setSaved(
                    ref: EpisodeRef,
                    saved: Boolean,
                ) {
                    calls += "saved=$saved"
                }
            }
        val ref = EpisodeRef(podcast.id, "a")
        val target = EpisodeTarget(ref, "Episode a", played = false)

        fun entity(state: DownloadState) =
            DownloadEntity(ref.podcastId, ref.guid, "https://x/a.mp3", "a.mp3", state, requestedAt = 0)
        var download by androidx.compose.runtime.mutableStateOf<DownloadEntity?>(null)
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                EpisodeActionsSheet(target, handler, onDismiss = {}, download = download)
            }
        }
        compose.onNodeWithText("Download").performClick()
        download = entity(DownloadState.DOWNLOADING)
        compose.onNodeWithText("Cancel download").performClick()
        download = entity(DownloadState.DONE)
        compose.onNodeWithText("Remove download").performClick()
        download = entity(DownloadState.FAILED)
        compose.onNodeWithText("Download").assertIsDisplayed()
        assertEquals(listOf("download", "remove", "remove"), calls)
    }
}
