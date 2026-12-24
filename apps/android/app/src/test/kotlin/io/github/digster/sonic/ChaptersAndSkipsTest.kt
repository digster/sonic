package io.github.digster.sonic

import androidx.compose.foundation.clickable
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertCountEquals
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.hasAnyAncestor
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.stringPreferencesKey
import io.github.digster.sonic.core.data.download.AutoDownload
import io.github.digster.sonic.core.model.Chapter
import io.github.digster.sonic.core.model.EpisodeRef
import io.github.digster.sonic.core.playback.PlayerState
import io.github.digster.sonic.core.playback.SkipLengths
import io.github.digster.sonic.core.playback.SleepSetting
import io.github.digster.sonic.core.playback.SoundSettings
import io.github.digster.sonic.settings.Settings
import io.github.digster.sonic.settings.SettingsRepository
import io.github.digster.sonic.ui.bookmarks.BookmarkDraft
import io.github.digster.sonic.ui.components.EpisodeState
import io.github.digster.sonic.ui.episode.EpisodeActions
import io.github.digster.sonic.ui.episode.EpisodeScreen
import io.github.digster.sonic.ui.episode.EpisodeUiState
import io.github.digster.sonic.ui.player.ChapterList
import io.github.digster.sonic.ui.player.PlayerActions
import io.github.digster.sonic.ui.player.PlayerScreen
import io.github.digster.sonic.ui.settings.SettingsActions
import io.github.digster.sonic.ui.settings.SettingsScreen
import io.github.digster.sonic.ui.settings.SettingsStatus
import io.github.digster.sonic.ui.show.SkipChapters
import io.github.digster.sonic.ui.theme.Look
import io.github.digster.sonic.ui.theme.SonicTheme
import io.github.digster.sonic.ui.theme.ThemeChoice
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** Chapters in the player and on the episode page, and skip lengths from Settings. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [36], qualifiers = "w411dp-h891dp")
class ChaptersAndSkipsTest {
    @get:Rule
    val compose = createComposeRule()

    @get:Rule
    val folder = TemporaryFolder()

    private val chapters =
        listOf(
            Chapter(0, "Intro"),
            Chapter(60_000, "Interview"),
            Chapter(600_000, null),
        )

    private fun state(positionMs: Long) =
        PlayerState(
            episode = EpisodeRef(podcast.id, "a"),
            title = "Fog signals, explained",
            podcastTitle = "Harbour Lights",
            isPlaying = true,
            positionMs = positionMs,
            durationMs = 1_800_000,
        )

    private class Recorder : PlayerActions {
        val calls = mutableListOf<String>()

        override fun togglePlayPause() = Unit

        override fun seekBack() {
            calls += "back"
        }

        override fun seekForward() {
            calls += "forward"
        }

        override fun seekTo(positionMs: Long) {
            calls += "seek $positionMs"
        }

        override fun setSpeed(speed: Float) = Unit

        override fun setSleep(setting: SleepSetting) {
            calls += "sleep $setting"
        }
    }

    private fun player(
        positionMs: Long,
        chapters: List<Chapter> = this.chapters,
        skips: SkipLengths = SkipLengths(),
    ): Recorder {
        val actions = Recorder()
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                PlayerScreen(
                    state(positionMs),
                    SleepSetting.Off,
                    actions,
                    onClose = {},
                    chapters = chapters,
                    skipLengths = skips,
                )
            }
        }
        return actions
    }

    @Test
    fun `the player names the chapter playing, as the mockup does`() {
        player(positionMs = 90_000)
        compose.onNodeWithText("Chapter 2 of 3, Interview").assertIsDisplayed()
    }

    @Test
    fun `a chapter without a title is named by its number`() {
        player(positionMs = 700_000)
        compose.onNodeWithText("Chapter 3 of 3").assertIsDisplayed()
    }

    @Test
    fun `next and previous chapter jump to chapter starts`() {
        val actions = player(positionMs = 90_000)
        compose.onNodeWithContentDescription("Next chapter").performClick()
        compose.onNodeWithContentDescription("Previous chapter").performClick() // 30 s in: back to its start
        assertEquals(listOf("seek 600000", "seek 60000"), actions.calls)
    }

    @Test
    fun `in the last chapter there is no next one`() {
        player(positionMs = 700_000)
        compose.onNodeWithContentDescription("Next chapter").assertIsNotEnabled()
    }

    @Test
    fun `the chapter list opens from the label and goes to the chosen chapter`() {
        val actions = player(positionMs = 90_000)
        compose.onNodeWithText("Chapter 2 of 3, Interview").performClick()
        compose.onNodeWithText("Chapters").assertIsDisplayed()
        compose.onNodeWithText("Intro").performClick()
        assertEquals(listOf("seek 0"), actions.calls)
    }

    @Test
    fun `without chapters there is no chapter label, control or sleep option`() {
        player(positionMs = 90_000, chapters = emptyList())
        compose.onNodeWithContentDescription("Next chapter").assertDoesNotExist()
        compose.onNodeWithText("Chapter", substring = true).assertDoesNotExist()
        compose.onNodeWithText("Sleep timer").performClick()
        compose.onNodeWithText("End of chapter").assertDoesNotExist()
    }

    @Test
    fun `with chapters the sleep timer can stop at the end of one`() {
        val actions = player(positionMs = 90_000)
        compose.onNodeWithText("Sleep timer").performClick()
        compose.onNodeWithText("End of chapter").performScrollTo().performClick()
        assertEquals(listOf("sleep EndOfChapter"), actions.calls)
    }

    @Test
    fun `the skip buttons carry the lengths in Settings`() {
        val actions = player(positionMs = 90_000, skips = SkipLengths(backSec = 10, forwardSec = 45))
        compose.onNodeWithContentDescription("Back 10 seconds").performClick()
        compose.onNodeWithContentDescription("Forward 45 seconds").performClick()
        compose.onNodeWithText("45").assertIsDisplayed()
        assertEquals(listOf("back", "forward"), actions.calls)
    }

    @Test
    fun `the episode page lists chapters, and one plays from its start`() {
        val calls = mutableListOf<Long?>()
        val actions =
            object : EpisodeActions {
                override fun setSkipRules(rules: List<String>) = Unit

                override fun play(startAtMs: Long?) {
                    calls += startAtMs
                }

                override fun pause() = Unit

                override fun setSaved(saved: Boolean) = Unit

                override fun download() = Unit

                override fun removeDownload() = Unit

                override fun playNext() = Unit

                override fun openShow() = Unit

                override fun openTranscript() = Unit

                override fun more() = Unit

                override fun play(
                    ref: EpisodeRef,
                    positionSec: Long,
                ) = Unit

                override fun edit(bookmark: BookmarkDraft) = Unit
            }
        val state =
            EpisodeUiState(
                ref = EpisodeRef(podcast.id, "a"),
                title = "Fog signals, explained",
                podcastTitle = "Harbour Lights",
                followed = true,
                imageUrl = null,
                publishedAt = null,
                durationSec = 1800,
                numbering = null,
                notes = "Notes",
                link = null,
                state = EpisodeState.Unplayed,
                saved = false,
                download = null,
                playable = true,
                chapters = listOf(Chapter(0, "Intro"), Chapter(62_500, "Interview")),
            )
        compose.setContent { SonicTheme(dynamicColor = false) { EpisodeScreen(state, false, actions, onBack = {}) } }
        compose.onNodeWithText("1:02").assertIsDisplayed()
        compose.onNodeWithText("Interview").performClick()
        assertEquals(listOf<Long?>(62_500), calls)
    }

    @Test
    fun `settings choose the skip lengths`() {
        val calls = mutableListOf<String>()
        val actions =
            object : SettingsActions {
                override fun setRefreshInterval(minutes: Int) = Unit

                override fun refreshNow() = Unit

                override fun setKeepAwake(on: Boolean) = Unit

                override fun openSamsungSleepingApps() = Unit

                override fun setSkipBack(seconds: Int) {
                    calls += "back=$seconds"
                }

                override fun setSkipForward(seconds: Int) {
                    calls += "forward=$seconds"
                }

                override fun setSound(sound: SoundSettings) = Unit

                override fun setSkipAds(value: Boolean) = Unit

                override fun setLook(look: Look) = Unit

                override fun setNotifyNewEpisodes(value: Boolean) = Unit

                override fun allowNotifications() = Unit

                override fun setWifiOnly(value: Boolean) = Unit

                override fun setAutoDownload(value: AutoDownload) = Unit

                override fun setRemoveAfterPlaying(value: Boolean) = Unit
            }
        compose.setContent {
            SonicTheme(
                dynamicColor = false,
            ) { SettingsScreen(Settings(), SettingsStatus(), "0.1.0", actions, onBack = {}) }
        }
        compose.onNodeWithText("15 seconds").performScrollTo().assertIsDisplayed()
        compose.onNodeWithText("Skip back").performScrollTo().performClick()
        compose.onNode(hasText("15 seconds") and hasAnyAncestor(isDialog())).assertIsSelected()
        compose.onNodeWithText("10 seconds").performClick()
        compose.onNodeWithText("Skip forward").performScrollTo().performClick()
        compose.onNodeWithText("90 seconds").performClick()
        assertEquals(listOf("back=10", "forward=90"), calls)
    }

    @Test
    fun `a chapter's like is skipped by the words chosen, and not any more by the same button`() {
        var rules by mutableStateOf(listOf("ads"))
        val chapters = listOf(Chapter(0, "Hello"), Chapter(60_000, "Sponsor: Acme"), Chapter(90_000, "Ads"))
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                ChapterList(
                    chapters,
                    null,
                    onSelect = {},
                    skipRules = rules,
                    onSkipRules = { rules = it },
                    askForWords = { title, onSkip, _ ->
                        Text("Words of $title", Modifier.clickable { onSkip("Sponsor") })
                    },
                )
            }
        }
        compose.onAllNodesWithText("Skipped").assertCountEquals(1)
        compose.onNodeWithContentDescription("Always skip chapters like “Sponsor: Acme”").performClick()
        compose.onNodeWithText("Words of Sponsor: Acme").performClick()
        compose.onNodeWithText("Words of Sponsor: Acme").assertDoesNotExist()
        assertEquals(listOf("ads", "Sponsor"), rules)
        compose.onAllNodesWithText("Skipped").assertCountEquals(2)
        compose.onNodeWithContentDescription("Stop skipping chapters like “Ads”").performClick()
        assertEquals(listOf("Sponsor"), rules)
    }

    @Test
    fun `chapters of a show that is not followed cannot be skipped`() {
        compose.setContent { SonicTheme(dynamicColor = false) { ChapterList(listOf(Chapter(0, "Hello")), null, {}) } }
        compose.onNodeWithContentDescription("Always skip chapters like “Hello”").assertDoesNotExist()
    }

    @Test
    fun `a show's settings take and drop chapters to skip`() {
        var rules by mutableStateOf(listOf("Ads"))
        compose.setContent {
            SonicTheme(dynamicColor = false) {
                SkipChapters(rules, onChange = { rules = it }) { onSkip, _ ->
                    Text("Words", Modifier.clickable { onSkip("Sponsors") })
                }
            }
        }
        repeat(2) {
            compose.onNodeWithContentDescription("Add chapters to skip").performClick()
            compose.onNodeWithText("Words").performClick()
        }
        assertEquals(listOf("Ads", "Sponsors"), rules)
        compose.onNodeWithContentDescription("Stop skipping “Ads”").performClick()
        assertEquals(listOf("Sponsors"), rules)
    }

    @Test
    fun `skip lengths are kept, and only the offered ones`() =
        runBlocking {
            val settings = SettingsRepository(PreferenceDataStoreFactory.create { folder.newFile("s.preferences_pb") })
            assertEquals(15, settings.current().skipBackSec)
            assertEquals(30, settings.current().skipForwardSec)
            settings.setSkipBack(5)
            settings.setSkipForward(60)
            assertEquals(5 to 60, settings.current().let { it.skipBackSec to it.skipForwardSec })
            assertTrue(runCatching { settings.setSkipBack(7) }.isFailure)
        }

    @Test
    fun `searches are kept, the latest first, until they are removed`() =
        runBlocking {
            val settings = SettingsRepository(PreferenceDataStoreFactory.create { folder.newFile("s.preferences_pb") })

            suspend fun recent() = settings.recentSearches.first()
            assertEquals(emptyList<String>(), recent())
            listOf("bread", "50% \"rye\"", "Bread").forEach { settings.addRecentSearch(it) }
            assertEquals(listOf("Bread", "50% \"rye\""), recent())
            settings.removeRecentSearch("Bread")
            assertEquals(listOf("50% \"rye\""), recent())
            settings.clearRecentSearches()
            assertEquals(emptyList<String>(), recent())
        }

    @Test
    fun `the look is kept, and a theme this version does not know is the default`() =
        runBlocking {
            val store = PreferenceDataStoreFactory.create { folder.newFile("s.preferences_pb") }
            val settings = SettingsRepository(store)
            assertEquals(Look(), settings.current().look)
            val look = Look(ThemeChoice.MOSS, trueBlack = true, compactLists = true)
            settings.setLook(look)
            assertEquals(look, settings.current().look)
            store.edit { it[stringPreferencesKey("look.theme")] = "SEPIA" }
            assertEquals(look.copy(theme = ThemeChoice.WALLPAPER), settings.current().look)
        }

    @Test
    fun `the speed chosen last is kept, on a tenth`() =
        runBlocking {
            val settings = SettingsRepository(PreferenceDataStoreFactory.create { folder.newFile("s.preferences_pb") })
            assertEquals(1.0, settings.current().playbackSpeed, 0.0)
            settings.setPlaybackSpeed(1.7f.toDouble())
            assertEquals(1.7, settings.current().playbackSpeed, 0.0)
        }

    @Test
    fun `a speed from the player is kept for the show that has its own, else for all that have none`() =
        runBlocking {
            val container = (RuntimeEnvironment.getApplication() as SonicApplication).container
            val db = container.database
            db.podcasts().upsert(podcast.copy(id = "own", feedUrl = "https://e.com/own", playbackSpeed = 1.2))
            db.podcasts().upsert(podcast.copy(id = "none", feedUrl = "https://e.com/none"))

            container.rememberSpeed("own", 2f)
            assertEquals(2.0, db.podcasts().get("own")!!.playbackSpeed!!, 0.0)
            assertEquals(1.0, container.settings.current().playbackSpeed, 0.0)

            container.rememberSpeed("none", 1.5f)
            assertEquals(null, db.podcasts().get("none")!!.playbackSpeed)
            assertEquals(1.5, container.settings.current().playbackSpeed, 0.0)
        }
}
