# Handoff: run this branch on your own computer

Written 19 December 2026, at commit `5c0d645` of the branch
`claude/nifty-mccarthy-8l1pg6`, and updated the same evening after the first
run on the phone, and again after the second (version 0.1.1, branch
`home-groups-scripts-import-tui`), from Claude Code sessions on the owner's Mac. Everything
below happens on your computer and your phone; cloud sessions can reach
neither. This file is for you and for any session that continues the work.

## Where things stand

- **Phase 1 (the Android app) is built:** every screen in the plan, playback,
  Up Next, playlists, downloads, background refresh and notifications,
  chapters, onboarding, and Drive sync.
- **Checked:**
  - 285 unit and UI tests (1 skipped), lint with warnings as errors, debug
    and release builds: on the owner's Mac (and on GitHub's CI for what is
    merged).
  - The signed, R8-shrunk release build on the phone (Galaxy S22 Ultra,
    SM-S908W, Android 16), twice: see "Results of the device runs" below.
    The second run confirmed the three fixes from the first.
- **Done on the owner's Mac:** the signing key exists (`~/keys/sonic.jks`,
  alias `sonic`, SHA-1
  `65:6F:85:77:11:11:8F:30:57:CE:08:FA:10:68:9B:D2:A0:E8:B6:8A`) and
  `apps/android/keystore.properties` points at it. Both stay off git.
- **Scripts:** `scripts/android.sh` and `scripts/mac.sh` build, install and
  check each app, and find the JDK, SDK, signing key and phone themselves.
  `scripts/android.sh doctor` says what is ready.
- **Still to do:**
  - Drive is connected on the Mac and on the phone, and the two sync with each
    other (the owner's word, 22 December 2026). Left of step 5: whether sign-in
    still holds after 7 days, about 29 December, which is the phase 0 check.
  - Install 0.1.9 on the phone (`scripts/android.sh install`) and the new Mac app
    (`scripts/mac.sh sign` once, then `scripts/mac.sh install`): the checklist is in step 4,
    "Since 0.1.9", with "Since 0.1.8", "Since 0.1.7" and "Since 0.1.6"
    if that was not installed yet. If 0.1.5 was
    not installed yet, its list applies too: what 0.1.4 brought (the compact Library, searching
    by pulling down, a show's own speed and skips), and folders, listening history,
    bookmarks, transcripts, trim silence and voice boost. The checklist is in
    step 4, "Since 0.1.5". Both have to be new for bookmarks to go between them.
  - New-episode notifications on the phone wait for a real new episode.
- **Merged.** The branch's pull request, https://github.com/digster/sonic/pull/2,
  was merged into `main` on 19 December 2026; work goes on from `main`.
- **The Mac app has started** (19 December 2026, on the owner's Mac, branch
  `mac-app-foundations`): `apps/apple` holds the Xcode project and the
  SonicKit package, whose Swift ports of the Drive file rules and the feed
  reader pass every shared fixture and match the reference on all 37 real
  feeds. README, "Mac app", has the commands; phase 2 builds the screens,
  sync and playback on it.
- **The Mac library works** (19 December 2026, branch `mac-library`): the
  SwiftData library with the phone's rules, following by address, OPML
  import, refreshing (interval in Settings, on opening, ⌘R), and Home, the
  sidebar's shows, Show and Episode pages. Checked with six real feeds in an
  in-memory library inside the app's sandbox.
- **Mac search works** (21 December 2026, branch `mac-search`): the toolbar's
  search field finds shows in Apple's directory, reads pasted Apple Podcasts,
  Spotify and feed links, follows from the results and previews a show from
  its feed first. The rules are shared cases in `fixtures/directory/`, passed
  by `tools/` and SonicKit. Checked with live searches in an in-memory library
  inside the app's sandbox. The Spotify import, Drive sync and playback are
  next.
- **Android search works** (21 December 2026, branch `android-search`, built on
  `mac-search`): a Search tab with the same rules (`:core:directory`, held to
  `fixtures/directory/`), Follow from the results and a preview. Checked on
  an Android 16 emulator with live searches (words, Apple and Spotify links,
  a feed address, an unusable link, follow and preview); not yet on the
  phone, which was not connected.
- **Mac playback works** (21 December 2026, branch `mac-playback`): the
  player bar, the menu-bar player, Now Playing with media keys and AirPods,
  the Controls menu and Space, chapters, speed, the sleep timer, Up Next,
  downloads (by hand and automatic, removed once played), progress and
  history by the phone's rules. Checked by SonicKit's and the app's tests, by
  screens rendered from throwaway hosted tests, and by streaming a real
  episode silently through the player. Not yet tried by hand: the media keys,
  AirPods and Control Center, which need someone at the Mac. The first launch
  of this build moves the library on disk to schema version 2 (adds tables;
  nothing is lost).
- **Mac saved episodes and playlists work** (21 December 2026, branch
  `mac-saved-playlists`): Save and the Saved place; playlists in the sidebar,
  with their page, Add to Playlist, Play All, reordering, renaming, deleting,
  and importing a playlist file (File, Import Playlists). An episode of a show
  that is not followed plays, downloads and is listed from the details kept
  with it. So both files the terminal Spotify import writes can go into the Mac
  now. Checked by tests and rendered screens; not yet by hand: dragging a
  playlist's episodes, its context menu and a double click. The library moves
  to schema version 3 at the first launch (adds tables; nothing is lost).
- **Mac Drive sync is built** (22 December 2026, branch `mac-drive-sync`):
  Settings, Google Drive, Connect… (it asks for the Desktop client's JSON file
  the first time, then opens the browser); the phone's merge rules; sync on
  opening, before checks, after changes, on coming back to Sonic and on
  quitting. Checked by tests (two devices over one Drive in memory, a fake
  Drive server, a fake Google with the real loopback port), by rendered
  screens, and by a throwaway test of the Keychain and the listener inside the
  app's sandbox. **Not yet run against the real Drive**: that needs the owner
  to sign in (step 5).
- **Android sync is ready for a second device** (22 December 2026, version
  0.1.3, branch `android-sync-safety`, built on `mac-drive-sync`): turning sync
  off no longer withdraws Google's permission, which would have signed the Mac
  out; a paused episode no longer saves its old place over a synced one, and
  moves to it; a change made while a sync runs is sent by the next one. Checked
  by tests, one of them over the real playback service; not on the phone. Install
  0.1.3 before turning sync on there.

- **The Mac's Spotify import is built** (22 December 2026, branch
  `mac-spotify-import`, built on `app-icons`): File, Import from Spotify (⌥⌘O).
  Checked by tests (a fake Spotify with the real loopback port, a small library
  with every way a review can go), by rendered screens, by launching the real app
  in a copy of its own, and with the real directory and real feeds for a made-up
  Spotify library. **Not yet run on a real Spotify library** (step 6). The rules
  both imports match by are shared cases in `fixtures/spotify-import/`; the
  terminal import got stricter from writing them.

- **The owner's feedback, and a show's own settings** (22 December 2026, branch
  `feedback-and-show-settings`, Android 0.1.4). The Spotify import and the sync
  between the two devices work for the owner.
  - Phone: Library and the other tabs lose a gap at the top; search by pulling down
    in Library, a show and a playlist; a tap in a playlist opens the episode, and
    its button plays on from there. Checked on the Android 16 emulator; not yet on
    the phone, which was not connected.
  - Mac: a search field in the sidebar; descriptions laid out for reading; an info
    button on playlist rows; Save All, or the selected episodes. Checked by rendered
    screens with real shows, and by launching a copy of the real app.
  - Both: a show's own speed, and skips at the start and end of its episodes, which
    sync. Checked by tests with the real players' rules, and on the emulator with
    real episodes. By hand on the Mac: dragging and ⌘-clicking playlist rows next to
    the new button.

- **Folders, listening history, bookmarks, transcripts, trim silence and voice
  boost** (22 December 2026, branch `power-listening`, Android 0.1.5), on both apps.
  - The libraries on disk move to a new version at the first launch (Room 5,
    SwiftData 5); nothing is lost. Every feed is then read whole once, for the
    transcripts of episodes already in the library, so the first check takes longer.
  - Checked on the Android 16 emulator by updating 0.1.4 with real shows in it, and
    on the Mac by opening a library of 6,000 made-up episodes from the version before
    with a copy of the app. The owner's library was not touched.
  - Not checked: how trim silence and voice boost sound, bookmarks through the real
    Drive, and the Mac's save panel for the Markdown file.

- **Search, stats, chapter skips, show extras, sharing, themes, Spotlight and playback
  errors** (23 December 2026, branch `search-everywhere`, Android 0.1.6), on both apps unless
  said.
  - Search finds episodes of every show, bookmark notes and transcripts, with filters and
    recent searches; the Mac also searches inside a show and a playlist, and its shows and
    episodes are in Spotlight. Stats are in History. Chapters like one you choose are always
    skipped for that show, on both devices. A show's page has its people, support links and
    the shows it recommends. Share an episode, or a moment in it. Six themes, true black and
    compact lists are in Settings.
  - The phone says why an episode does not play. That showed that audio at plain `http://`
    addresses never played, on either app: it is now asked for over https.
  - The libraries on disk move to a new version at the first launch (Room 6, SwiftData 6);
    nothing is lost. Every feed is read whole once more, for the new fields.
  - Checked on the Android 16 emulator by updating 0.1.5 with a real show in it and then
    going through search, chapters, skipping, sharing, stats and themes with real episodes;
    on the Mac by rendered screens, by a real Spotlight index of its own, and by opening a
    library of 6,000 made-up episodes from the version before with a copy of the app. The
    owner's library was not touched.
  - The BBC's shows (Americast) play: their hosts redirect to plain addresses, and each step is
    now asked for over https. Unencrypted audio was allowed by the owner if it had to be; no
    surveyed show needs it, so it stays off.
  - Not checked: choosing a result in Spotlight itself (the app's side of it is tested), the
    Mac's sidebar in a dark theme (renders cannot show its glass), chapter skips and settings
    through the real Drive, and CI (its Mac job hangs; see the pull request before this one).

- **Casting from the phone, clips on both apps, and the Mac's CI** (23 December 2026, branches
  `mac-ci-hang` and, built on it, `cast-and-clips`, Android 0.1.7).
  - Casting: the player's button lists the Google Home speakers, groups and TVs in reach, and the
    episode goes over with its place, skips, Up Next and sleep timer. Checked by tests with a
    speaker that has no network, over the real playback service, and on a real Google Nest Mini
    from the Android 16 emulator: the handover with its place, play, skip, pause, the end and Up
    Next, a pause and a stop from elsewhere, and back to the phone. It found two faults, both
    fixed: a speaker that gave up once ended the playing, and a stop from elsewhere would have
    put an episode back to where its playing began. Not tried: the owner's phone, the volume
    keys, a speaker group, a long stretch with the phone locked, a speaker that is unplugged.
  - Clips: up to two minutes, as an M4A file. Checked by tests, on the emulator (cut from a
    stream, heard, and handed to Android's list of apps), and on the Mac by rendered screens and
    by cutting a real streamed episode inside the sandbox. By hand on the Mac: dragging the
    ends, and the share and save panels.
  - The Mac job on GitHub hung since `power-listening` because reading a file for trim silence
    waited on Swift's threads. Fixed, and the whole job passed on GitHub in 8 minutes.
  - Casting from the Mac was researched here, and built next (below).

- **OPML export on both apps, and casting from the Mac** (23 December 2026, branches
  `opml-export` and, built on it, `mac-casting`, Android 0.1.8).
  - OPML: File, Export OPML (⇧⌘E), and Library's menu on the phone. Checked by shared cases, by
    the Mac's save panel in a test, and on the emulator with two real shows. Sonic's own import
    still ignores folders.
  - Casting: ⌘K, or the button in the player bar. The owner's choices: the Mac may sleep, quitting
    leaves the speaker playing, a busy speaker may be interrupted, and the phone's episode can be
    taken over. Checked by tests against a speaker in memory that speaks the real protocol, by
    rendered screens, and on the real Nest Mini: playing, taking over from the phone app (on the
    emulator), quitting, sleep, and the end of an episode. It found five faults, all fixed.
    The installed app finds the speakers and plays on them (the owner's word).
  - **Not tried:** a closed lid, a speaker group, the owner's phone. `docs/casting-from-the-mac.md` has the list.

- **Transcripts, summaries, chapters and ads, made on the Mac** (23 December 2026, branch
  `on-device-listening`, Android 0.1.9).
  - The Mac listens to an episode with macOS's own speech recognition and language model, and the
    phone gets what comes of it through Drive (two new kinds of file). The owner's choices: the Mac
    makes them and the phone uses them; video is not built for now.
  - Checked on four real episodes, fetched for this and not kept: *Up First*, *Americast*, *99%
    Invisible* and *The Talk Show*, 3 h 7 min in all. Two had ads, 707 s; 701 s of them were found,
    and nothing of any episode was taken for one, *99% Invisible*'s on infomercials included. Four
    episodes are few: expect an ad missed now and then, and look for one that is none.
  - Checked by tests too: the rules with a scripted model, 24 of them broken on purpose; two devices
    over one Drive in memory; the phone's real playback service, on a speaker as well; and in the
    Mac app's sandbox with the real models, from an episode to a skipped ad. Screens rendered.
  - **Not tried:** the real Drive, the owner's phone and shows, another language than English, and
    how a long day of Summarize downloads feels on the Mac.

## Results of the device runs

### Second run: the fixes and the grouped Home

19 December 2026, release build 0.1.1 (2), installed with
`scripts/android.sh install`, driven over adb (uiautomator taps, media keys,
`dumpsys media_session`), media volume muted during the run.

- **Fault 1, a seek while paused: fixed.** Played the Podnews Weekly Review,
  paused at 10.8 s, next chapter (to 18.0 s) while paused, force-stopped
  Sonic straight away, reopened and pressed Play: it resumed at 18.05 s.
- **Fault 2, replaying after the download was removed: fixed.** Downloaded an
  Up First episode, dragged to its end; Sonic removed the played download.
  Play again: the log shows the missing file, then "the downloaded file of …
  is gone; streaming it instead", and the session played from the stream
  with no error.
- **Fault 3, a cancelled connection logged as an error: no error seen.** 14
  cold starts left within 0 to 0.4 s (release and debug builds): no "could not
  connect to the player". The fix drops a released connection without any log
  line, so a device cannot show whether the race was hit; the JVM test covers it.
- **Home grouped by show: works.** One row per show ("31 unplayed · 19 Dec"),
  closed at first; a tap opens it (chevron turns, episodes on a tint, date and
  length), again closes it; open groups stay open across a tab switch and
  back from the show; "All episodes" opens the show; counts drop as episodes
  start; Continue listening stays a flat list.
- Observations, not fixed: after following a show in the first run, the
  address field keeps the address, so the next one has to be cleared first;
  a recovered missing file still logs a warning with a full stack trace.

State left behind: Sonic 0.1.1 release, data cleared (`pm clear`: a fresh
first run), no downloads, media volume 3/15 as found, Sonic's network
unrestricted.

### First run

19 December 2026, release build 0.1.0 (1), installed with
`adb install -r --user 0`, driven over adb (taps, media keys, `dumpsys`).

Worked:

- First run: following two shows by address (one with `https://`, one bare),
  the notifications prompt, the battery exemption, opening Samsung's list,
  Start listening.
- Home lists new episodes, with artwork; pull to refresh; Settings shows the
  last check.
- Playback in the foreground service with a media notification; media keys:
  skip forward 30 s, back 15 s, pause, headset play/pause; speed 1.5x; sleep
  timer (5 minutes, paused on time); skip length changed in Settings (45 s)
  reaches the notification and the forward key.
- Resume after the app was force-stopped.
- Up Next: play next, play last, drag to reorder, swipe to remove.
- Playlists: create from "Add to playlist", open, Play all.
- Downloads: done in about a second by the WorkManager job; played with
  Sonic's network cut (and an undownloaded episode failed, proving the cut);
  removed once played.
- Chapters from a `podcast:chapters` file: episode page list, "Chapter 2 of
  23" label, segmented scrubber, next chapter.
- Saved episodes; the periodic background check (`refresh (SCHEDULED)`).
- R8 broke nothing that was exercised; no crash all run.

Faults found, each fixed after a failing test reproduced it (in the cloud
session of 19 December 2026), and confirmed on the phone in the second run:

1. **A seek made while paused is not saved.** Pause, jump (next chapter or
   the scrubber), and leave: after the process ends, the episode resumes at
   the pause point. Progress is saved every 15 s, on pause and before an
   episode is replaced (`PlaybackRecorder`, `core/playback`), never on a seek
   while paused. Drive sync would carry the old position too.
   *Fixed:* every seek is saved at once (`PlaybackRecorder.seeked`, from the
   service's `onPositionDiscontinuity`); an episode that ended stays played.
   To check: pause, jump to the next chapter, force-stop Sonic, reopen.
2. **Replaying an episode whose download was removed fails.** Play a
   downloaded episode to its end (the download is removed), then press Play
   in the mini player: ExoPlayer still holds the deleted file and reports
   `FileNotFoundException` (ENOENT); the screen shows nothing. It should
   stream instead. *Fixed:* `MissingFileRecovery` answers a missing local
   file by asking the library again (which now gives the stream) and goes on
   from the same position. To check: download, play to the end, press Play.
3. **A cancelled player connection is logged as an error.** If the activity
   stops before its `MediaController` connects (the phone locks right after
   Sonic opens), `PlayerConnection.connect` logs `could not connect to the
   player` with a `CancellationException`, which `release()` caused on
   purpose. Not an error. *Fixed:* a connection released or replaced before
   it finished is dropped quietly; a real failure is still logged, and the
   next command now connects again instead of waiting for the next start.

Smaller observations:

- Playback errors show nothing on screen (a known gap, closed in 0.1.6). They are
  logged under `sonic.player` too ("playback of … failed: ERROR_CODE_…").
- Once Background activity is allowed, Android sets Sonic to Unrestricted and
  Samsung's Never sleeping apps picker no longer offers Sonic, so the
  "Add Sonic with + in the list" step cannot be followed (One UI on Android
  16). The copy, or treating the step as done, may need a change.
- Not exercised: the lock screen itself (the phone stayed unlocked), Drive,
  OPML and Spotify imports, automatic downloads, the Wi-Fi-only wait.

State left behind: Sonic installed with its data cleared (a fresh first run,
notification permission not yet granted), battery Unrestricted, media volume
as found, and USB debugging authorised for the Mac.

## 1. Prepare the computer

`scripts/android.sh doctor` checks all of this and says what is missing.

You need git, JDK 21, the Android SDK and `adb`. Gradle downloads itself
(wrapper 9.9.4). On a Mac with Homebrew, one way:

```bash
brew install openjdk@21
```

```bash
brew install --cask android-commandlinetools
```

Run Gradle with JDK 21 as `JAVA_HOME`: the build compiles for Java 21 and
does not download a JDK by itself. With Homebrew's:

```bash
export JAVA_HOME="$(brew --prefix openjdk@21)/libexec/openjdk.jdk/Contents/Home"
```
 Point `ANDROID_HOME` at the SDK (Homebrew's
command-line tools live in `/opt/homebrew/share/android-commandlinetools`),
accept the licences and add the packages:

```bash
sdkmanager --licenses
```

```bash
sdkmanager "platforms;android-37.2" "build-tools;37.0.0" "platform-tools"
```

Get the repository (work goes on from `main`):

```bash
git clone https://github.com/digster/sonic.git
```

Optional, to confirm the computer builds what CI built (a few minutes; the
first test run downloads Robolectric's Android jars). From `apps/android/`:

```bash
./gradlew spotlessCheck test lint assembleDebug
```

**If Android Studio is already installed** (as on the owner's Mac, checked
19 December 2026), none of the Homebrew steps above are needed:

- Any JDK 21 works. Check `/usr/libexec/java_home -V`, then set
  `JAVA_HOME` to it, for example
  `/Library/Java/JavaVirtualMachines/zulu-21.jdk/Contents/Home`. A default
  `JAVA_HOME` that points at Java 8 fails the build.
- Point Gradle at Studio's SDK with `sdk.dir=/Users/<you>/Library/Android/sdk`
  in `apps/android/local.properties`, which git ignores.
- No `sdkmanager` is needed: when the SDK's licence is already accepted, AGP
  installs `platforms;android-37.2` and the build tools it uses (36.0.0) on the
  first build. `adb` is in the SDK's `platform-tools/`.

On that Mac the full check passed in 2 minutes 15 seconds: 271 tests,
1 skipped, 0 failures.

The cloud sessions needed a Maven Central mirror script in `~/.gradle/init.d/`
because of rate limits on a shared address. A home connection should not need
it; see LEARNINGS.md, "Cloud sessions", if Gradle reports HTTP 429.

## 2. Create the signing key (once, and keep it)

`scripts/android.sh key` does this step: it asks for a password, creates the
key at `~/keys/sonic.jks`, writes `keystore.properties` and prints the SHA-1.
It refuses if a key already exists.

Every build the phone sees must be signed with this one key. Android only
updates an app signed with the key it was installed with, and Google sign-in
is registered against the key's fingerprint. Keep the key and a backup outside
the repository; git ignores `*.jks` and `keystore.properties` anyway.

```bash
keytool -genkeypair -v -keystore ~/keys/sonic.jks -alias sonic -keyalg RSA -keysize 4096 -validity 36500
```

Create `apps/android/keystore.properties`:

```properties
storeFile=/Users/you/keys/sonic.jks
storePassword=…
keyAlias=sonic
keyPassword=…
```

Note the key's SHA-1 for step 5 (the `SHA1:` line):

```bash
keytool -list -v -keystore ~/keys/sonic.jks -alias sonic
```

## 3. Prepare the phone

1. Settings, About phone, Software information: tap **Build number** seven
   times. Developer options appears at the bottom of Settings.
2. Developer options: turn on **USB debugging**.
3. Settings, Security and privacy: turn off **Auto Blocker** while installing
   (it blocks commands over USB). Turn it back on afterwards.
4. Connect the cable and accept "Allow USB debugging?" on the phone. If the
   prompt never appears and `adb devices` says `unauthorized`, open the USB
   notification and change **Use USB for** from "Charging phone only" to
   **Transferring files / Android Auto**: on the S22 Ultra the prompt only
   came up after that. This should list the phone as `device`:

```bash
adb devices
```

Without a cable: Developer options, Wireless debugging, "Pair device with
pairing code", then `adb pair <address>` and `adb connect <address>`.

## 4. Install and try it

From the repository's root:

```bash
scripts/android.sh install
```

Or by hand, from `apps/android/`:

```bash
./gradlew assembleRelease && adb install -r --user 0 app/build/outputs/apk/release/app-release.apk
```

If the release build closes as soon as it opens, it is probably R8 shrinking
something the app needs. Install the debug build instead, with
`./gradlew assembleDebug` and then `adb install -r` on
`app/build/outputs/apk/debug/app-debug.apk`. It uses the same key, so the
library stays, and it logs more. Capture the log either way:

```bash
adb logcat | grep -E "sonic\.|AndroidRuntime"
```

First-run checklist (the plan's "manual run in the real app before each phase
closes"). Ticked items passed on 19 December 2026; notes say what was left
out:

- [x] The first run opens. Import `subscriptions.opml` and
      `spotify-playlist.json` from `sonic-tools spotify-import`, or follow a
      show by its address. *(Following by address; the imports wait for the
      real Spotify run.)*
- [x] Step 2: allow notifications and background activity, then add Sonic to
      Samsung's Never sleeping apps. *(Once background activity is allowed,
      Samsung's picker does not offer Sonic; see the observations above.)*
- [x] Home lists new episodes. Pull to refresh works. Settings shows the last
      check.
- [x] Play an episode. Lock the phone: the lock-screen and notification
      controls work, skip lengths follow Settings, and headset buttons work.
      *(Media notification and keys checked; the lock screen itself was not
      looked at.)*
- [x] Leave and reopen: the episode resumes where it stopped. Speed and the
      sleep timer work. *(Except a seek made while paused: fault 1.)*
- [x] Up Next: play next, reorder, and swipe to remove.
- [ ] Playlists: the imported Spotify playlist plays. *(A playlist made in
      the app plays; the Spotify file has not been produced yet.)*
- [x] Download an episode. It plays offline in flight mode, and is removed
      once played. *(Offline for Sonic alone, not flight mode; replaying it
      afterwards fails: fault 2.)*
- [x] An episode with chapters shows them, and its scrubber is cut into
      chapters.
- [ ] A few hours later, a background check has run (Settings shows the time),
      and any new episode was notified.
- [ ] Search (since 0.1.2, not yet on the phone): a name finds shows; an Apple
      Podcasts link and a Spotify show link each find their show; Follow
      from the results turns to Following and the show is in Library; a
      result's preview lists its episodes; the search is still there after
      switching tabs. *(A scheduled check ran; no new
      episode has been notified yet.)*

Since 0.1.5, on the phone and on the Mac:

- [ ] After the update the shows, places and playlists are as they were. One check
      for new episodes later, an episode with a transcript has a Transcript button.
- [ ] Trim silence (the player's speed control): pauses get shorter and no word is
      cut. On the Mac this needs a downloaded episode, and starts at the next pause.
- [ ] Voice boost, with an episode that is quiet or has uneven voices: evener and
      louder within a few seconds, without hiss rising in the pauses.
- [ ] Put shows in a folder on one device: the other shows the folder after a sync.
- [ ] Bookmark a moment with a note on one device: it is on the other after a sync,
      and plays from there. Then change the note, and remove it.
- [ ] Save the bookmarks as Markdown on the Mac, and on the phone.
- [ ] A transcript follows the playback, finds a word, and plays from a paragraph.

Since 0.1.6, on the phone and on the Mac:

- [ ] After the update the shows, places and playlists are as they were. After one check for
      new episodes, a show that names its people lists them (Podcasting 2.0 does).
- [ ] Search finds an episode by a word in its title, and a bookmark by its note; the filters
      narrow the episodes.
- [ ] In an episode with chapters, mark a sponsor's chapter to be always skipped: playing
      jumps over the next one. After a sync the other device skips it too.
- [ ] Share from a moment: the message has the episode's page and the time.
- [ ] Stats, from History, look right for this week.
- [ ] Choose a theme, true black and compact lists. On the Mac, look at the sidebar and the
      player bar in dark mode.
- [ ] On the Mac: ⌘Space, an episode's title, Return: Sonic opens its page, also after its
      window was closed.
- [ ] In flight mode, play an episode that is not downloaded: the phone says why it does not
      play, and Play tries again once there is a network.

Since 0.1.7, on the phone and on the Mac:

- [ ] In the player, the button between the speed and the sleep timer lists your speakers.
      Choose one: the episode goes on there from the same place, and its name is in the player.
- [ ] While it plays there: pause, skip, a chapter, the volume keys, the notification, and "Hey
      Google, pause". Lock the phone for ten minutes: it plays on, and the place is kept.
- [ ] Let an episode end on the speaker: it is played, and Up Next goes on there.
- [ ] A downloaded episode plays on the speaker too, and so does the speaker group. A speaker
      that Spotify is using may be missing from the list for a while.
- [ ] Choose This phone: it goes on here. Unplug the speaker instead: the phone waits, paused.
- [ ] Share a clip… on both: listen, move an end, listen again, and send it to someone. On the
      Mac also Save…, and AirDrop.

Since 0.1.8, on the phone and on the Mac:

- [ ] `scripts/mac.sh sign`, then install. Allow the Keychain (Always Allow) once more; the next
      install does not ask.
- [ ] ⌘K on the Mac: macOS asks about the local network. After that the speakers are listed.
- [ ] Choose one while an episode plays: it goes on there from the same place. Pause, skip, the
      volume in the list, a media key, "Hey Google, pause", and This Mac.
- [ ] Play on a speaker from the phone, pause the Mac, and choose that speaker on the Mac: the
      episode appears there and the sound does not stop. The phone is paused at that place, and
      stays so when its app is closed: the speaker plays on.
- [ ] Quit Sonic while a speaker plays, wait a minute, open it again: it shows where the speaker is.
- [ ] Close the lid for a few minutes and open it: the same.
- [ ] Export your shows on both, and compare the two files: only the date differs.

Since 0.1.9, on the phone and on the Mac:

- [ ] On the Mac, Summarize on the page of an episode you know. Is the summary right? Do the
      chapters begin where the subject changes? Is there a transcript, if the show has none?
- [ ] One with ads: they are marked in orange under the scrubber, where the ads are. Skip Ad goes
      past one. Turn on Skip Ads and play up to one: it is skipped, and Go back plays it.
- [ ] Is anything skipped that is no ad? Note the show and the time.
- [ ] After a sync the phone's page of that episode has the summary, and the transcript opens.
      Play it there: the ads are marked, unless the show put others into the phone's copy.
- [ ] Turn on Settings, Summaries, Summarize downloads, and download a few episodes on the Mac.
- [ ] On the Mac, with an episode in the player bar, scroll a long description to its end: the
      last line is above the bar.
- [ ] The player is glass over the page: scroll artwork under it, in light and dark mode and with a
      theme, and with Reduce Transparency on. Can its buttons and times be read? Open a page, drag
      the sidebar and close it: the bar stays, as wide as the page.
- [ ] Resize the Mac window by a corner and drag the sidebar's edge, on Home and on a show with many
      episodes, with something in the player: both follow the pointer, and the bar with them.
- [ ] Settings, Appearance, Transparency on the Mac: the window follows the slider at once, and shows
      the desktop at Clear. Can everything be read over a white window in dark mode? Try it with
      another app in front too, and with Reduce Transparency on, when the slider is off.
- [ ] Point at a title and at a show's name, in a playlist and in the player bar: each is
      underlined, and a click opens the episode or the show. Drag a row by its title.
- [ ] In the sidebar and in the phone's Library, the show you heard last is first. Play another
      for a moment: it moves to the top. After a sync it is at the top on the other device too.
- [ ] Sort both by Recently Updated: the show whose episode came out last is first, and a show
      moves up when a check finds a new one.

## 5. Connect Google Drive

Follow README.md, "Connecting Google Drive":

1. Create the Cloud project.
2. Turn on the Drive API.
3. Set the audience to **External** and leave it in **Testing**.
4. Add your own Google address as a test user.
5. Add the `drive.file` scope.
6. Create an Android client for `io.github.digster.sonic` with the SHA-1 from
   step 2 (`scripts/android.sh fingerprint` prints it), and a Desktop client
   for the Mac.

Then, on the phone: Settings, Google Drive, turn on **Drive sync**. On the Mac:
Settings (⌘,), Google Drive, **Connect…**, and choose the Desktop client's JSON
file. Whichever connects second should find the first one's folder.

Checks:

- [ ] Google asks for the account, warns that it has not verified the app
      (continue), and asks for access to Sonic's own files.
- [ ] Settings shows "Signed in as …" and a last sync time.
- [ ] drive.google.com has a `Sonic` folder with `subscriptions.json`,
      `saved.json`, `progress.json` and `playlists.json`, plus
      `history-2026.json` once something has been played and `bookmarks.json`
      once a moment has been marked. Each is readable JSON.
- [ ] Unfollow a show. About 30 seconds later, `subscriptions.json` has it
      under `removed`.
- [ ] Turn Drive sync off and on again. It finds the same folder and
      reconnects without asking anything, since neither side would gain
      anything from a merge.
- [ ] After 7 days: Sonic either still syncs, or Settings asks to sign in
      again; after signing in it finds the same folder and nothing is lost.
      This is the phase 0 sign-in check (Testing may end sign-in weekly).

Between the two devices, once both are connected:

- [ ] The second one to connect shows what a merge would add, and has
      everything after Merge.
- [ ] Follow a show on one: it reaches the other within minutes (the Mac takes
      it on coming back to Sonic after five minutes, or with ⇧⌘R).
- [ ] Pause an episode on the phone, wait half a minute, open the Mac: it
      resumes at the phone's place. Then the other way round, quitting Sonic on
      the Mac straight after pausing.
- [ ] Finish an episode on one: it is played on the other.
- [ ] Disconnect on the Mac: the phone stays signed in. Then turn sync off on
      the phone with the Mac connected: the Mac stays signed in.
- [ ] Turn sync on again on the phone: Google asks which account to use, and a
      sync more than an hour later still works without asking.
- [ ] Rebuild and open the Mac app: macOS asks about the Keychain at most once
      (Always Allow).

## 6. Bring your Spotify library over

On the Mac: File, Import from Spotify (⌥⌘O). README, "Using it", says how it
goes; the window shows how to make the Spotify app it needs.

- [ ] Spotify's page asks only to read your library; agreeing comes back to Sonic.
- [ ] The number of shows and saved episodes is right.
- [ ] Look through **Needs a Look**, and a few that need none: the right show?
- [x] Import. The shows are in the sidebar, and the playlist opens and plays. *(Works, 22 December 2026.)*
- [ ] The last page's list of what stayed behind: is anything there that has a
      feed after all?
- [ ] A minute later the phone has the shows and the playlist, through Drive.

Then Settings, Spotify, **Save and follow on Spotify too**:

- [ ] Spotify's page asks to change your library, and agreeing comes back to Sonic.
- [ ] Save an episode in Sonic: it is in Your Episodes on Spotify within seconds. Settings counts it.
- [ ] Save an older one, and one of today. Were both found, and are they the right ones?
- [ ] Follow a show in Sonic, one you do not follow on Spotify: it is followed there, and is the right one.
- [ ] Save an episode on the phone, and follow a show. After a sync both are on Spotify too.
- [ ] Take an episode out of Saved and unfollow a show: both stay on Spotify.

## Troubleshooting

| What you see | Likely cause |
| --- | --- |
| `adb devices` is empty or "unauthorized" | Auto Blocker is on, the cable only charges, or the USB-debugging prompt was not accepted. No prompt at all: set Use USB for to Transferring files |
| "Shell does not have permission to access user 150" | Samsung's Secure Folder is user 150. Add `--user 0` (`adb install -r --user 0 …`, `pm list packages --user 0`) |
| `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | The installed copy was signed with another key. Uninstalling removes its library, so only do it before you rely on the data |
| Release build closes at start | R8 shrinking; try the debug build and send the `AndroidRuntime` lines |
| Settings: "Google does not recognise this build" | The Android client's package name or SHA-1 does not match the signing key. A debug build without `keystore.properties` uses the SDK's debug key |
| Settings: "The Drive API is turned off" | Step 2 of the Cloud setup is missing, or still taking effect (a few minutes) |
| Settings asks to sign in again after about a week | Expected in Testing: sign-in for test users may expire 7 days after consent. Sign in again; to stop it, Publish app (README, "Connecting Google Drive") |
| Google says the account cannot use the app | The account is missing from the project's test users (Audience, Test users) |
| Spotify's page says INVALID_CLIENT | The client ID is wrong, or the redirect address in the Spotify app is not exactly `http://127.0.0.1:8888/callback`. Cancel in Sonic, then Change… |
| "Spotify refused access to your library" | The Spotify app's owner has no Premium, or you signed in with another account: add it under User Management in the app's settings |
| Background checks stop after a few days | Samsung put Sonic to sleep. Check that Sonic's battery use is Unrestricted (App info, Battery) and Keep Sonic awake is on; add it to Never sleeping apps if Samsung offers it |

## For a Claude Code session on this computer

- **Read first:**
  - `CLAUDE.md` (kept empty).
  - The last two files in `memory/`.
  - `LEARNINGS.md`.
  - `ARCHITECTURE.md`, which explains the modules, the data flow, sync's
    rules and the build commands.
  - `docs/plan.html`, which is the plan; its roadmap says what is next.
- **House rules from the owner's instructions:**
  - Commits are by `digster <3542726+digster@users.noreply.github.com>`, with
    no co-author lines.
  - Every prompt is appended to `PROMPT.md`, and a summary of each session
    goes in `memory/YYYY-MM-DD.md`.
  - A bug gets a failing test first.
  - Keep README, ARCHITECTURE and LEARNINGS current.
  - Never add Claude as an author.
- **Branches:** the Android branch (`claude/nifty-mccarthy-8l1pg6`) is merged
  through digster/sonic#2, the Mac foundations through digster/sonic#3. Start
  new work from `main` on a branch named for the task.
- **Things only this computer can do:**
  - Install and watch logcat (`scripts/android.sh install`, `log`).
  - Run the Spotify import on the real Spotify library, in the Mac app or
    with `tools/` (`uv run sonic-tools spotify-import`): the other open phase 0
    item. Either serves.
  - The Mac app, which needs Xcode (27, on this Mac): `apps/apple`, phase 2.
- **Where to look when something breaks:**
  - Start-up wiring: `app/.../AppContainer.kt`.
  - Sync: `app/.../sync/SyncCoordinator.kt`, then
    `core/data/.../sync/DriveSync.kt`, then
    `core/drive/.../DriveRestClient.kt`.
  - Playback: `core/playback/.../PlaybackService.kt`.
  - Refresh: `app/.../refresh/`.
  - Logs carry the tags `sonic.app`, `sonic.sync`, `sonic.feed`,
    `sonic.player`, `sonic.downloads`, `sonic.playlists`, `sonic.drive`,
    `sonic.db` and `sonic.speed`.
- **After a device run:** record what passed and what failed in `memory/`
  and in "Results" above. The plan's progress note in `docs/plan.html` is
  also a Claude artifact, https://claude.ai/artifact/CktVSVHNHv1xJ8p4ET1DJX,
  republished with it. LEARNINGS, "Testing on the phone", has the adb
  techniques the first run used.

## What to send back

If you come back to the cloud session instead, send:

- the checklist with what failed;
- any `AndroidRuntime` stack trace from logcat;
- what Settings' Google Drive section says, if Drive does not connect.
