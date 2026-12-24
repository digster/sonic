package io.github.digster.sonic

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import io.github.digster.sonic.core.model.EpisodeDigest
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.playback.DigestInPlay
import io.github.digster.sonic.core.playback.FakeSpeaker
import io.github.digster.sonic.core.playback.PlaybackProblem
import io.github.digster.sonic.core.playback.PlayerState
import io.github.digster.sonic.core.playback.SkippedAd
import io.github.digster.sonic.core.playback.SleepSetting
import io.github.digster.sonic.core.playback.SoundOutput
import io.github.digster.sonic.core.playback.SoundSettings
import io.github.digster.sonic.core.playback.SpeakerDevice
import io.github.digster.sonic.ui.player.MiniPlayer
import io.github.digster.sonic.ui.player.PlayerActions
import io.github.digster.sonic.ui.player.PlayerScreen
import io.github.digster.sonic.ui.player.SpeakersList
import io.github.digster.sonic.ui.player.clock
import io.github.digster.sonic.ui.player.speedLabel
import io.github.digster.sonic.ui.theme.SonicTheme
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36])
class PlayerScreenTest {
    @get:Rule
    val compose = createComposeRule()

    private class RecordingActions : PlayerActions {
        val calls = mutableListOf<String>()

        override fun togglePlayPause() {
            calls += "toggle"
        }

        override fun seekBack() {
            calls += "back"
        }

        override fun seekForward() {
            calls += "forward"
        }

        override fun seekTo(positionMs: Long) {
            calls += "seek $positionMs"
        }

        override fun setSpeed(speed: Float) {
            calls += "speed $speed"
        }

        override fun setSleep(setting: SleepSetting) {
            calls += "sleep $setting"
        }
    }

    private val playing =
        PlayerState(
            episode = EpisodeRef(podcast.id, "a"),
            title = "Fog signals, explained",
            podcastTitle = "Harbour Lights",
            isPlaying = true,
            positionMs = 754_000,
            durationMs = 2_640_000,
            speed = 1.2f,
        )

    @Test
    fun `the player shows the episode, the times and the speed`() {
        compose.setContent {
            SonicTheme(
                dynamicColor = false,
            ) { PlayerScreen(playing, SleepSetting.Off, RecordingActions(), onClose = {}) }
        }
        compose.onNodeWithText("Fog signals, explained").assertIsDisplayed()
        compose.onNodeWithText("12:34").assertIsDisplayed()
        compose.onNodeWithText("−31:26").assertIsDisplayed()
        compose.onNodeWithText("Speed 1.2×").assertIsDisplayed()
        compose.onNodeWithContentDescription("Pause").assertIsDisplayed()
    }

    @Test
    fun `the controls reach the player`() {
        val actions = RecordingActions()
        compose.setContent {
            SonicTheme(dynamicColor = false) { PlayerScreen(playing, SleepSetting.Off, actions, onClose = {}) }
        }
        compose.onNodeWithContentDescription("Pause").performClick()
        compose.onNodeWithContentDescription("Back 15 seconds").performClick()
        compose.onNodeWithContentDescription("Forward 30 seconds").performClick()
        assertEquals(listOf("toggle", "back", "forward"), actions.calls)
    }

    @Test
    fun `an episode that does not play says why, in both players, and can be tried again`() {
        val actions = RecordingActions()
        val failed = playing.copy(isPlaying = false, problem = PlaybackProblem.CONNECTION)
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                Column {
                    Box(Modifier.weight(1f)) { PlayerScreen(failed, SleepSetting.Off, actions, onClose = {}) }
                    MiniPlayer(failed, onTogglePlayPause = {}, onOpen = {})
                }
            }
        }
        compose.onAllNodesWithText("Can't reach the episode. Check your connection.").assertCountEquals(2)
        compose.onNodeWithText("Try again").performClick()
        assertEquals(listOf("toggle"), actions.calls)
    }

    private val withAds =
        DigestInPlay.State(playing.episode, ads = listOf(EpisodeDigest.Ad(750_000, 800_000)))

    @Test
    fun `an ad has a button past it, and after one that was skipped there is the way back`() {
        val actions = RecordingActions()
        var state by mutableStateOf(playing)
        var digest by mutableStateOf(withAds)
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                PlayerScreen(state, SleepSetting.Off, actions, onClose = {}, digest = digest)
            }
        }
        compose.onNodeWithText("Skip ad").performClick()
        state = playing.copy(positionMs = 801_000)
        compose.onNodeWithText("Skip ad").assertDoesNotExist()
        digest = withAds.copy(skipped = SkippedAd(750_100, 800_000))
        compose.onNodeWithText("Ad skipped. Go back").performClick()
        state = playing.copy(positionMs = 811_000)
        compose.onNodeWithText("Ad skipped. Go back").assertDoesNotExist()
        assertEquals(listOf("seek 800000", "seek 750100"), actions.calls)
    }

    @Test
    fun `skipping ads is switched with the speed, on a speaker too`() {
        val switched = mutableListOf<Boolean>()
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                PlayerScreen(
                    playing,
                    SleepSetting.Off,
                    RecordingActions(),
                    onClose = {},
                    output = SoundOutput.On(FakeSpeaker()),
                    onSkipAds = { switched += it },
                )
            }
        }
        compose.onNodeWithText("Speed 1.2×").performClick()
        compose.onNodeWithText("Skip ads").performScrollTo().performClick()
        assertEquals(listOf(true), switched)
    }

    @Test
    fun `sharing offers the episode, or the moment of the tap`() {
        val shared = mutableListOf<Long?>()
        var state by mutableStateOf(playing)
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                PlayerScreen(state, SleepSetting.Off, RecordingActions(), onClose = {}, onShare = { _, at ->
                    shared += at
                })
            }
        }
        compose.onNodeWithContentDescription("Share").performClick()
        state = playing.copy(positionMs = 800_000)
        compose.onNodeWithText("Share from 12:34").performClick()
        compose.onNodeWithContentDescription("Share").performClick()
        compose.onNodeWithText("Share episode").performClick()
        assertEquals(listOf(754L, null), shared)
    }

    @Test
    fun `speed is chosen in a dialog`() {
        val actions = RecordingActions()
        compose.setContent {
            SonicTheme(dynamicColor = false) { PlayerScreen(playing, SleepSetting.Off, actions, onClose = {}) }
        }
        compose.onNodeWithText("Speed 1.2×").performClick()
        compose.onNodeWithText("1.5×").performClick()
        compose.onNodeWithText("Done").performClick()
        assertEquals(listOf("speed 1.5"), actions.calls)
    }

    @Test
    fun `the speed's dialog switches trim silence and voice boost at once`() {
        var sound by mutableStateOf(SoundSettings(voiceBoost = true))
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                PlayerScreen(
                    playing,
                    SleepSetting.Off,
                    RecordingActions(),
                    onClose = {},
                    sound = sound,
                    onSound = { sound = it },
                )
            }
        }
        compose.onNodeWithText("Speed 1.2×").performClick()
        compose.onNodeWithText("Voice boost").performScrollTo().assertIsOn()
        compose
            .onNodeWithText("Trim silence")
            .performScrollTo()
            .assertIsOff()
            .performClick()
            .assertIsOn()
        assertEquals(SoundSettings(trimSilence = true, voiceBoost = true), sound)
    }

    @Test
    fun `the sleep timer is chosen in a dialog`() {
        val actions = RecordingActions()
        compose.setContent {
            SonicTheme(dynamicColor = false) { PlayerScreen(playing, SleepSetting.Off, actions, onClose = {}) }
        }
        compose.onNodeWithText("Sleep timer").performClick()
        compose.onNodeWithText("Off").assertIsDisplayed()
        compose.onNodeWithText("End of episode").performScrollTo().performClick()
        assertEquals(listOf("sleep EndOfEpisode"), actions.calls)
    }

    @Test
    fun `a running sleep timer counts down`() {
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                PlayerScreen(
                    playing,
                    SleepSetting.At(
                        untilMillis = 1_000_000 + 125_000,
                    ),
                    RecordingActions(),
                    onClose = {
                    },
                    nowMillis = { 1_000_000 },
                )
            }
        }
        compose.onNodeWithText("2:05").assertIsDisplayed()
    }

    @Test
    fun `the mini player opens the player and toggles playback`() {
        var opened = false
        var toggled = false
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                MiniPlayer(playing, onTogglePlayPause = { toggled = true }, onOpen = {
                    opened =
                        true
                })
            }
        }
        compose.onNodeWithContentDescription("Pause").performClick()
        compose.onNodeWithText("Fog signals, explained").performClick()
        assertEquals(true to true, toggled to opened)
    }

    @Test
    fun `times and speeds are written compactly`() {
        assertEquals("0:05", clock(5_000))
        assertEquals("12:34", clock(754_000))
        assertEquals("1:02:03", clock(3_723_000))
        assertEquals("0:00", clock(-1))
        assertEquals("1×", speedLabel(1f))
        assertEquals("1.2×", speedLabel(1.2f))
        assertEquals("0.5×", speedLabel(0.5f))
        assertEquals("3×", speedLabel(3f))
    }

    @Test
    fun `without a choice of speakers there is no button, and with one it asks where to play`() {
        var asked = 0
        var canChoose by mutableStateOf(false)
        compose.setContent {
            SonicTheme {
                PlayerScreen(
                    playing,
                    SleepSetting.Off,
                    RecordingActions(),
                    onClose = {},
                    onChooseOutput = if (canChoose) ({ asked++ }) else null,
                )
            }
        }
        compose.onNodeWithContentDescription("Play on a speaker").assertDoesNotExist()
        canChoose = true
        compose.onNodeWithContentDescription("Play on a speaker").performClick()
        assertEquals(1, asked)
    }

    @Test
    fun `while a speaker plays its name is shown, and what it cannot do is not offered`() {
        compose.setContent {
            SonicTheme {
                Column {
                    Box(Modifier.weight(1f)) {
                        PlayerScreen(
                            playing.copy(speed = 2f),
                            SleepSetting.Off,
                            RecordingActions(),
                            onClose = {},
                            output = SoundOutput.On(FakeSpeaker("Kitchen")),
                            onChooseOutput = {},
                        )
                    }
                    MiniPlayer(playing, onTogglePlayPause = {}, onOpen = {}, speaker = "Kitchen")
                }
            }
        }
        compose.onNodeWithText("Kitchen", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithText("On Kitchen").assertIsDisplayed() // the mini player
        compose.onNodeWithText("Speed 2×").performClick()
        compose.onNodeWithText("Trim silence", substring = false).assertDoesNotExist()
        compose.onNodeWithText("work on the phone only", substring = true).performScrollTo().assertIsDisplayed()
    }

    @Test
    fun `the list of speakers says where it plays, and what went wrong`() {
        val chosen = mutableListOf<String>()
        var output by mutableStateOf<SoundOutput>(SoundOutput.Phone())
        var devices by mutableStateOf(emptyList<SpeakerDevice>())
        compose.setContent {
            SonicTheme {
                SpeakersList(output, devices, onPhone = { chosen += "phone" }, onDevice = { chosen += it.id })
            }
        }
        compose.onNodeWithText("This phone").assertIsSelected()
        compose.onNodeWithText("Looking for speakers…").assertIsDisplayed()

        devices =
            listOf(
                SpeakerDevice("1", "Kitchen", SpeakerDevice.Kind.SPEAKER),
                SpeakerDevice("2", "Upstairs", SpeakerDevice.Kind.GROUP),
            )
        compose.onNodeWithText("Looking for speakers…").assertDoesNotExist()
        compose.onNodeWithText("Speaker group").assertIsDisplayed()
        compose.onNodeWithText("Kitchen").performClick()
        output = SoundOutput.Connecting("Kitchen")
        compose.onNodeWithText("Connecting to Kitchen…").assertIsDisplayed()
        compose.onNodeWithText("This phone").assertIsNotSelected()
        output = SoundOutput.On(FakeSpeaker("Kitchen"))
        compose.onNodeWithText("Kitchen").assertIsSelected()
        compose.onNodeWithText("This phone").performClick()
        assertEquals(listOf("1", "phone"), chosen)

        output = SoundOutput.Phone(failed = "Kitchen")
        compose.onNodeWithText("Can't connect to Kitchen", substring = true).assertIsDisplayed()
    }
}
