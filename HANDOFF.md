# Handoff: run this branch on your own computer

Written 19 December 2026, at commit `5c0d645` of the branch
`claude/nifty-mccarthy-8l1pg6`. Everything below happens on your computer and
your phone; the cloud sessions that built this could reach neither. This file
is for you and for a Claude Code session you start on the computer.

## Where things stand

- **Phase 1 (the Android app) is built:** every screen in the plan, playback,
  Up Next, playlists, downloads, background refresh and notifications,
  chapters, onboarding, and Drive sync.
- **Checked so far:**
  - 270 unit and UI tests, on Robolectric, the JVM and fakes.
  - Lint, with warnings as errors.
  - Debug and release builds.
  - CI is green on GitHub.
- **Never done yet:**
  - The app has never run on a real phone.
  - Drive sync has only run against an in-memory Drive and a fake Drive
    server, never against Google.
  - The release build is shrunk by R8, and nothing has started it on a device
    yet.
- **The work is on this branch only.** It has not been merged into `main`,
  and there is no pull request.

Goal of the local session, in order:

1. Install Sonic on the phone (Samsung Galaxy S22 Ultra, Android 16) and go
   through the first-run checklist below.
2. Create the Google Cloud project and connect Drive.
3. Prove the phase 0 "Drive sign-in check" on the phone: sign-in still works
   after 7 days. The Mac half waits for the Mac app.

## 1. Prepare the computer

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

Get the branch:

```bash
git clone https://github.com/digster/sonic.git
```

```bash
cd sonic && git checkout claude/nifty-mccarthy-8l1pg6
```

Optional, to confirm the computer builds what CI built (a few minutes; the
first test run downloads Robolectric's Android jars). From `apps/android/`:

```bash
./gradlew spotlessCheck test lint assembleDebug
```

The cloud sessions needed a Maven Central mirror script in `~/.gradle/init.d/`
because of rate limits on a shared address. A home connection should not need
it; see LEARNINGS.md, "Cloud sessions", if Gradle reports HTTP 429.

## 2. Create the signing key (once, and keep it)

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
4. Connect the cable and accept "Allow USB debugging?" on the phone. This
   should list the phone as `device`:

```bash
adb devices
```

Without a cable: Developer options, Wireless debugging, "Pair device with
pairing code", then `adb pair <address>` and `adb connect <address>`.

## 4. Install and try it

From `apps/android/`:

```bash
./gradlew assembleRelease && adb install -r app/build/outputs/apk/release/app-release.apk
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
closes"):

- [ ] The first run opens. Import `subscriptions.opml` and
      `spotify-playlist.json` from `sonic-tools spotify-import`, or follow a
      show by its address.
- [ ] Step 2: allow notifications and background activity, then add Sonic to
      Samsung's Never sleeping apps.
- [ ] Home lists new episodes. Pull to refresh works. Settings shows the last
      check.
- [ ] Play an episode. Lock the phone: the lock-screen and notification
      controls work, skip lengths follow Settings, and headset buttons work.
- [ ] Leave and reopen: the episode resumes where it stopped. Speed and the
      sleep timer work.
- [ ] Up Next: play next, reorder, and swipe to remove.
- [ ] Playlists: the imported Spotify playlist plays.
- [ ] Download an episode. It plays offline in flight mode, and is removed
      once played.
- [ ] An episode with chapters shows them, and its scrubber is cut into
      chapters.
- [ ] A few hours later, a background check has run (Settings shows the time),
      and any new episode was notified.

## 5. Connect Google Drive

Follow README.md, "Connecting Google Drive":

1. Create the Cloud project.
2. Turn on the Drive API.
3. Set the audience to **Personal**. This choice is permanent.
4. Add the `drive.file` scope.
5. Create an Android client for `io.github.digster.sonic` with the SHA-1 from
   step 2.

Then, in Sonic, Settings, Google Drive, turn on **Drive sync**.

Checks:

- [ ] Google asks for the account and for access to Sonic's own files.
- [ ] Settings shows "Signed in as …" and a last sync time.
- [ ] drive.google.com has a `Sonic` folder with `subscriptions.json`,
      `saved.json`, `progress.json` and `playlists.json`, plus
      `history-2026.json` once something has been played. Each is readable
      JSON.
- [ ] Unfollow a show. About 30 seconds later, `subscriptions.json` has it
      under `removed`.
- [ ] Turn Drive sync off and on again. It finds the same folder, and
      because both sides now hold a library, it asks before merging; the
      question should say neither side gains anything new.
- [ ] After 7 days: sync still works without signing in again. This is the
      phase 0 sign-in check.

## Troubleshooting

| What you see | Likely cause |
| --- | --- |
| `adb devices` is empty or "unauthorized" | Auto Blocker is on, the cable only charges, or the USB-debugging prompt was not accepted |
| `INSTALL_FAILED_UPDATE_INCOMPATIBLE` | The installed copy was signed with another key. Uninstalling removes its library, so only do it before you rely on the data |
| Release build closes at start | R8 shrinking; try the debug build and send the `AndroidRuntime` lines |
| Settings: "Google does not recognise this build" | The Android client's package name or SHA-1 does not match the signing key. A debug build without `keystore.properties` uses the SDK's debug key |
| Settings: "The Drive API is turned off" | Step 2 of the Cloud setup is missing, or still taking effect (a few minutes) |
| Sign-in lapses after 7 days | The project's audience is External in Testing; it should be Personal, or published In production |
| Background checks stop after a few days | Samsung put Sonic to sleep. Add it to Never sleeping apps, and turn Keep Sonic awake on |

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
- **Keep working on this branch** (`claude/nifty-mccarthy-8l1pg6`) unless the
  owner says otherwise. No pull request has been asked for.
- **Things only this computer can do:**
  - Install and watch logcat.
  - Run `tools/` (`uv run sonic-tools spotify-import`) against the real
    Spotify library, the other open phase 0 item.
  - The Mac app, which needs Xcode, for phase 2.
- **Where to look when something breaks:**
  - Start-up wiring: `app/.../AppContainer.kt`.
  - Sync: `app/.../sync/SyncCoordinator.kt`, then
    `core/data/.../sync/DriveSync.kt`, then
    `core/drive/.../DriveRestClient.kt`.
  - Playback: `core/playback/.../PlaybackService.kt`.
  - Refresh: `app/.../refresh/`.
  - Logs carry the tags `sonic.app`, `sonic.sync`, `sonic.feed`,
    `sonic.player` and `sonic.downloads`.
- **When the first device run is done:** record what passed and what failed
  in `memory/`, and tick the phase 1 item "Signed release build installed with
  adb install -r" in `docs/plan.html`. The plan is also a Claude artifact,
  https://claude.ai/artifact/CktVSVHNHv1xJ8p4ET1DJX, to update with it.

## What to send back

If you come back to the cloud session instead, send:

- the checklist with what failed;
- any `AndroidRuntime` stack trace from logcat;
- what Settings' Google Drive section says, if Drive does not connect.
