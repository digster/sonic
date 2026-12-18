# Sonic — build plan

_Last updated: 2026-12-18. Status: proposal, nothing built yet._
_Feature scope is in [FEATURES.md](FEATURES.md)._

## Summary

Sonic is a personal, ad-free podcast player for Mac and Android, with iOS and
web to follow. There is no server. Each app fetches RSS feeds and audio
directly from publishers and keeps its own data in the store its platform
recommends. The only shared state is a small JSON file of subscriptions in a
public GitHub repository: the Mac app writes it through git, and the Android
app reads it over plain HTTPS with no credentials.

Recommended shape, all open to change in [§3](#3-decisions-to-confirm):

- Two native apps: Swift/SwiftUI on the Mac (the same code later serves iOS)
  and Kotlin/Jetpack Compose on Android.
- Subscriptions in a separate public "library" repository.
- Build order: shared contract first, then Android, then Mac, then the power
  features on both.

## 1. Requirements as understood

| # | Requirement | Consequence for the design |
| --- | --- | --- |
| R1 | No ads from the app, ever | No ad SDKs, analytics or accounts |
| R2 | Best features of Spotify, Apple Podcasts, Pocket Casts and peers | See [FEATURES.md](FEATURES.md) |
| R3 | Mac and Android now; web and iOS later | Platform-neutral sync format; Apple code shared between Mac and iOS |
| R4 | No paid Android developer account; one device | Sideloaded APK, self-signed, installed over ADB |
| R5 | Subscriptions sync through a public GitHub repo | Versioned JSON file is the contract between apps |
| R6 | Mac updates a local clone or raises a PR | Two write modes in the Mac app |
| R7 | Android never writes to GitHub | Unauthenticated read-only sync; no token on the phone |
| R8 | Everything else uses platform-recommended storage | SwiftData / Room and friends; playback state stays on the device |

## 2. Things to know before committing to this

1. **Ads inside the audio remain.** Leaving Spotify removes the ads Spotify
   adds. Ads that the publisher or its hosting company put into the audio file
   reach every RSS app. Sonic's answer is fast skipping, per-show intro/outro
   skip, private ad-free feeds, and (stretch) on-device ad detection. Details in
   [FEATURES.md §4](FEATURES.md#4-what-a-different-app-can-and-cannot-do-about-ads).
2. **Spotify-only shows have no RSS feed.** The import step reports them.
3. **The subscription list is public.** Anyone can see what you follow. Private
   feed URLs contain a personal token, so they are never written to the repo.
4. **Listening progress does not cross devices.** It follows from R7 and R8:
   the phone cannot publish its position. Options for later are in
   [§9](#9-later-options-for-progress-sync).
5. **Android install rules are tightening, but not for this case.** Google's
   [developer verification](https://developer.android.com/developer-verification)
   applies from 30 Sep 2026 in Brazil, Indonesia, Singapore and Thailand and
   expands globally from 2027, per Google's timeline. Installs over ADB are
   [exempt](https://developer.android.com/developer-verification/guides/faq),
   and a free limited-distribution account (up to 20 devices, no ID) exists as
   a fallback. Sonic installs over ADB.
6. **No Apple developer account is assumed.** The Mac app is built and run
   locally. An iOS app on a real phone is impractical without the paid
   programme (free signing expires after 7 days), so budget for that when iOS
   comes up.
7. **New-episode alerts are polled, not pushed.** With no server, a
   notification arrives at the next background refresh (about hourly).

## 3. Decisions to confirm

Each row has a recommended default. The plan below assumes the defaults.

| # | Decision | Recommended | Why | Alternatives |
| --- | --- | --- | --- | --- |
| D1 | App technology | Two native apps: Swift/SwiftUI (Mac, later iOS) and Kotlin/Compose (Android) | R8 asks for platform-recommended storage. A podcast app is mostly OS integration: background audio, media session, downloads, car, widgets. With no backend, the only logic worth sharing is feed parsing and the sync format, which shared test fixtures keep in step | **Kotlin Multiplatform core + native UIs**: one copy of feed and sync logic, but the Apple side stores data through a Kotlin library instead of SwiftData, and builds get more complex. **Flutter**: one codebase for all four platforms, weakest OS media integration, non-native storage |
| D2 | Where the library data lives | A separate public repo, e.g. `digster/sonic-library` | Data commits stay out of the code history and CI. The Mac app's clone is not your development checkout, so it never collides with work in progress. A token for PR mode can be scoped to data only. Anyone else can use the app with their own repo | A `library/` folder on a dedicated branch of `digster/sonic`; a folder on `main` |
| D3 | Mac write mode | Commit and push directly by default; PR mode as a setting | One owner, so a PR per subscription is friction. PR mode covers protected branches | PR always |
| D4 | What syncs | Subscriptions, folders, per-show settings | Matches R8. Positions would be one-way and would publish a listening log | Add a one-way "continue from Mac" file later ([§9](#9-later-options-for-progress-sync)) |
| D5 | Build order | Contract → Android → Mac | The phone is where the Spotify replacement happens. Android needs only the JSON file, which the import tool produces. Android can be built and tested in cloud sessions; the Mac app needs Xcode on your Mac | Mac first; both in parallel after phase 0 |
| D6 | Podcast directory | iTunes Search API (no key); Podcast Index when a key is supplied | Works out of the box; Podcast Index adds Podcasting 2.0 data | Podcast Index only |
| D7 | Minimum OS | The macOS you run; the Android version on your phone | One user, no legacy to carry | — |

Two facts needed from you: whether you have a paid Apple developer account, and
which Android phone and OS version this is for.

## 4. Architecture

### 4.1 Overview

```mermaid
flowchart LR
  subgraph Mac["Mac app — reads and writes the library"]
    MUI[SwiftUI] --> MDB[(SwiftData)]
    MDB --> OUT[Sync outbox]
    OUT --> GIT[Local git clone]
  end
  GIT -- "commit + push, or branch + PR" --> GH[("Public GitHub repo: subscriptions.json")]
  GH -- "fetch, fast-forward" --> GIT
  GH -- "HTTPS GET with ETag, no credentials" --> SYNC[Sync worker]
  subgraph Android["Android app — reads the library"]
    SYNC --> ADB[(Room)]
    ADB --> AUI[Compose UI]
  end
  FEEDS[("Publishers: RSS feeds and audio")] --> MDB
  FEEDS --> ADB
```

Three rules hold the design together:

- **Local database first.** Each app's UI reads only its own database. GitHub
  being slow or down never blocks listening.
- **The JSON file is the API.** Apps never share code, only this file, its JSON
  Schema, and test fixtures.
- **One writer.** Only the Mac app (and you, by hand) change the file, so there
  is no multi-device conflict problem to solve.

### 4.2 The library repository

```
sonic-library/
├── subscriptions.json     # source of truth
├── subscriptions.opml     # generated on every write; imports into any podcast app
├── README.md
└── .github/workflows/validate.yml   # schema check on every push and PR
```

```json
{
  "schemaVersion": 1,
  "updatedAt": "2026-12-18T18:03:00Z",
  "generatedBy": "sonic-mac/0.1.0",
  "podcasts": [
    {
      "id": "917393e3-1b1e-5cef-ace4-edaa54e1f810",
      "feedUrl": "https://feeds.example.com/show.xml",
      "title": "Example Show",
      "author": "Example Media",
      "artworkUrl": "https://cdn.example.com/cover.jpg",
      "ids": { "itunes": 123456789 },
      "subscribedAt": "2026-12-18T18:03:00Z",
      "folder": "Tech",
      "settings": { "playbackSpeed": 1.2, "skipIntroSec": 30, "autoDownload": "latest" }
    }
  ]
}
```

Format rules:

- `id` is the show's `podcast:guid` from the feed, or the UUIDv5 the
  Podcasting 2.0 spec derives from the feed URL when the feed has none. It
  survives a feed moving to a new URL.
- Only `id` and `feedUrl` are required. Everything else is a cache or optional.
- `settings` are defaults; a device may override them locally.
- Readers ignore unknown fields. Adding a field does not change
  `schemaVersion`; removing or re-meaning one does.
- The writer is deterministic (sorted entries and keys, fixed indentation,
  trailing newline), so every commit is a minimal, readable diff.
- Removing a show removes its entry. Git history is the audit log.
- Private feeds are never serialised (see [§4.7](#47-secrets-and-privacy)).

One file, not one file per show: the phone then needs a single request, and
with one writer there are no merge conflicts to avoid.

### 4.3 Mac → GitHub (write path)

The Mac app drives the system `git` (and `gh` for pull requests), so it reuses
the credentials already set up on your Mac and stores no token. This requires
the app to run without the App Sandbox, which is fine for a locally built app.
A second writer that talks to the GitHub REST API with a token is designed in
but not built until iOS or web needs it.

Setup, once: point the app at an existing clone, or let it clone the library
into its Application Support folder (recommended; the app then owns that
checkout). A pre-flight check confirms the remote, branch, clean state and push
access.

Each change:

1. The action updates SwiftData immediately and records an entry in a
   persistent outbox (`subscribe`, `unsubscribe`, `update`).
2. After a short quiet period, or on quit, the sync engine runs:
   1. `git fetch`, fast-forward to the remote.
   2. Read the remote file, apply the outbox entries to it by `id`, write JSON
      and OPML.
   3. Commit only the library files, with a message such as
      `library: subscribe "Example Show"`.
   4. **Direct mode:** push. If the remote moved, repeat from step 1 (three
      attempts). **PR mode:** push to a rolling `sonic/library-sync` branch and
      open a PR if none is open; optionally enable auto-merge.
3. On success the outbox is cleared. On failure it is kept and the app shows
   "2 changes waiting to sync" with the reason.

The same fetch also brings in outside edits (a hand edit on GitHub, an OPML
import by PR): shows without pending local changes take the remote value.

Merging is always done on parsed data, never on text, so git never has to
resolve a JSON conflict. The app never force-pushes, never resets a clone it
does not own, and pauses with an explanation if the clone is dirty, on another
branch, or mid-merge.

### 4.4 GitHub → Android (read path)

1. Fetch `https://raw.githubusercontent.com/{owner}/{repo}/{branch}/subscriptions.json`
   with `If-None-Match`. Fall back to the REST contents endpoint on failure.
   GitHub [tightened unauthenticated limits](https://github.blog/changelog/2025-05-08-updated-rate-limits-for-unauthenticated-requests/)
   in 2025, so the app syncs rarely and backs off on `429`.
2. Validate: well-formed, supported `schemaVersion`, sane contents.
3. Reconcile into Room in one transaction: add new shows, update changed ones
   (matched by `id`), unsubscribe removed ones.
4. Queue a feed refresh for anything new.

Triggers: app open (at most every few minutes), pull-to-refresh, and a periodic
WorkManager job a few times a day. The raw endpoint is cached for about five
minutes, so a new subscription reaches the phone within minutes of opening the
app, or on a manual refresh.

Repository coordinates are a build-time default plus a Settings field. The Mac
app can show them as a QR code for first-time setup.

The phone still allows **local-only** subscriptions, marked as such. They are
needed for private feeds and make the phone usable on its own.

### 4.5 Local data per platform

| Concern | macOS (later iOS) | Android |
| --- | --- | --- |
| UI | Swift 6, SwiftUI | Kotlin, Jetpack Compose, Material 3 |
| Shows, episodes, queue, positions, playlists, stats | SwiftData | Room (with Paging) |
| Preferences | UserDefaults / `@AppStorage` | DataStore |
| Secrets (private feeds, API keys) | Keychain | Keystore-backed encryption |
| Audio downloads | `URLSession` background downloads into Application Support | Media3 download manager into app-specific storage |
| Playback | AVFoundation, Now Playing and remote commands | Media3 ExoPlayer inside a `MediaSessionService` |
| Background work | `NSBackgroundActivityScheduler` (`BGTaskScheduler` on iOS) | WorkManager |
| Logging | `os.Logger` with categories (sync, feed, player, downloads) | Timber to Logcat, same categories |
| Tests | Swift Testing, XCUITest | JUnit, Robolectric, Compose UI tests |

Both databases key an episode by show `id` plus the episode GUID (falling back
to the audio URL). Nothing uses that across devices today, but it keeps
progress sync possible later without a migration.

Storage sits behind a small repository interface on each platform, so a store
can be swapped if SwiftData or Room hits a limit with tens of thousands of
episodes.

Library versions are pinned when each project is scaffolded, from current
documentation (for example [Media3 1.10](https://android-developers.googleblog.com/2026/03/media3-110-is-out.html)
and the [Xcode 27 toolchain](https://www.apple.com/newsroom/2026/06/apple-aids-app-development-with-new-intelligence-frameworks-and-advanced-tools/)).

### 4.6 Feeds, discovery and playback

- **Feeds.** Each device refreshes feeds itself with conditional requests
  (`ETag`, `Last-Modified`), a per-host concurrency limit, and back-off for
  failing feeds. Parsers cover RSS 2.0, the iTunes namespace and the
  [podcast namespace](https://github.com/Podcastindex-org/podcast-namespace).
  A permanent redirect updates the stored URL; on the Mac that is also written
  to the library.
- **Parity.** Swift and Kotlin parsers run against the same corpus of real
  feeds and must produce the same normalised output. This is what replaces a
  shared code library.
- **Discovery.** A `PodcastDirectory` interface with an iTunes Search
  implementation first, Podcast Index second. Pasting a Spotify or Apple
  Podcasts link resolves to the show's feed for confirmation.
- **Playback.** Start with the platform player on both sides (speed, skips,
  chapters, sleep timer). Trim silence and voice boost arrive in phase 3:
  Media3 has a silence-skipping processor built in; the Mac needs a custom
  audio-processing stage, which is the single largest piece of engine work in
  the plan.

### 4.7 Secrets and privacy

- No analytics, crash reporting or third-party SDKs that phone home.
- Private feeds live in a separate local table and in the Keychain / Keystore.
  The library serialiser cannot see them, and a test asserts that. The Mac can
  show a private feed as a QR code to hand it to the phone.
- API keys (Podcast Index, optional) are entered in Settings and stored in the
  Keychain / Keystore, never in the repo. `.env.example` documents anything
  the tools need.
- Commits made by the Mac app use your git identity. Use a GitHub no-reply
  address there, since the repo is public.
- The Android signing keystore stays out of git and is backed up. Losing it
  means reinstalling and losing local data.

### 4.8 Code repository layout

```
sonic/
├── apps/
│   ├── apple/            # Xcode project; SonicKit Swift package (domain, feeds, sync, player)
│   └── android/          # Gradle project; :app, :core:*, :feature:* modules
├── schema/               # JSON Schema for the library file + fixtures (the contract)
├── fixtures/feeds/       # Real-world feed corpus + expected normalised output
├── tools/                # uv-managed Python: Spotify import, OPML convert, validation
├── docs/                 # FEATURES.md, PLAN.md
└── .github/workflows/    # CI per area, path-filtered
```

## 5. Roadmap

Sizes are relative: S, M, L. Each phase ends with something usable.

### Phase 0 — Foundations (S)

- Confirm the decisions in §3.
- Create the library repo: schema v1, sample file, README, validation workflow.
- `schema/` with fixtures: valid, invalid, newer version, unknown fields.
- `fixtures/feeds/` with about 30 real feeds and their expected output.
- Scaffold both app projects with lint, formatting, logging and a first test.
- `tools/spotify-import`: read your followed shows from the Spotify Web API,
  match each to an RSS feed through the directory, write `subscriptions.json`,
  and list what could not be matched. Spotify offers no OPML export, so this is
  the migration path.
- CI: schema and tools on Linux, Android build and unit tests on Linux, Swift
  package tests on a macOS runner.

**Done when:** CI is green and the library repo holds your real subscriptions.

### Phase 1 — Android MVP (L)

- Onboarding: connect the library repo; first sync.
- Library sync worker, reconciliation, sync status in Settings.
- Feed refresh worker; new-episode notifications.
- Screens: Home (continue listening, new episodes), Library, Show, Episode,
  Player, Up Next, Downloads, Settings.
- Playback service: background audio, notification and lock-screen controls,
  headset buttons, audio focus, speed, configurable skips, position saved
  continuously, basic chapters, sleep timer.
- Downloads: manual, auto-download newest, Wi-Fi-only, auto-remove played.
- Signed release build installed with `adb install -r`.

**Done when:** a week of everyday listening on the phone without Spotify.

### Phase 2 — Mac MVP (L)

- Library in SwiftData; same core screens in a sidebar layout.
- Search and follow (directory, RSS URL, pasted Spotify/Apple link, OPML).
- Sync engine of §4.3: outbox, direct mode, PR mode, inbound changes, status.
- Playback with Now Playing, media keys, AirPods controls; menu-bar mini
  player; downloads.
- Setup assistant for the clone, with pre-flight checks.

**Done when:** following a show on the Mac puts it on the phone within minutes,
with no manual git step, in both write modes.

### Phase 3 — Power listening (L, shipped feature by feature)

Per-show settings (synced as defaults), trim silence, voice boost, chapter
skip rules, folders, smart and manual playlists, archive rules, inbox triage,
bookmarks with Markdown export, publisher transcripts with search and
tap-to-seek, episode search, stats and yearly recap, Podcasting 2.0 extras.

**Done when:** nothing in daily use is missed from Pocket Casts or Overcast.

### Phase 4 — Integrations and polish (M)

Android Auto, widget, Cast, clip and timestamp sharing; Mac Shortcuts,
Spotlight, AirPlay picker, widget; accessibility pass; local backup and
restore of listening state; optional APK builds attached to GitHub Releases.
Optional: follow from the phone without a token, by opening a pre-filled
GitHub issue that a workflow turns into a commit or PR.

### Phase 5 — Stretch (open-ended)

On-device transcription, generated chapters and summaries, ad-segment
detection with auto-skip, video podcasts.

### Later — iOS and web

- **iOS:** a new target on the same Xcode project reusing `SonicKit`. Read-only
  like Android, or writing through the REST writer with a token. Needs the paid
  Apple programme in practice.
- **Web:** a static PWA on GitHub Pages. Browsers cannot fetch most RSS feeds
  cross-origin, so a scheduled GitHub Action would publish pre-parsed feed JSON
  alongside the site. That same output could later speed up refresh on the
  phone.

## 6. Testing and quality

| Layer | What is tested | How |
| --- | --- | --- |
| Contract | Library file format | JSON Schema in CI; both apps decode the same fixtures |
| Feed parsing | Real-world feeds, odd dates, missing GUIDs, encodings, huge feeds | Shared corpus with expected output, run on both platforms |
| Mac sync | Subscribe, unsubscribe, offline, remote moved, dirty clone, PR mode | Integration tests against temporary bare git repos |
| Android sync | 200, 304, 404, 429, malformed, newer schema, emptied list | Mock web server plus reconciliation unit tests |
| Playback logic | Queue, resume position, sleep timer, skip rules | Unit tests against a fake player; Media3 test utilities |
| UI | Main flows | Compose UI tests; XCUITest smoke tests; manual run in a real app before each phase closes |

Every bug gets a failing test first. Every feature lands with tests, log
statements at sensible levels, and README/ARCHITECTURE updates.

## 7. Sync edge cases

| Case | Behaviour |
| --- | --- |
| Phone offline, GitHub down, or rate-limited | Keep the current library; retry with back-off |
| File missing, empty or invalid | Keep the current library; warning in Settings |
| `schemaVersion` newer than the app | Keep the current library; "update Sonic" banner |
| Unknown fields | Ignored |
| Show removed from the file | Unsubscribed on the phone; in-progress and downloaded episodes stay until finished or cleaned up |
| Feed URL changed, same `id` | URL updated; episodes and progress kept |
| Same show listed twice | De-duplicated by `id`, then by normalised URL |
| File suddenly lists zero shows | Not applied without confirmation |
| Mac offline when following | Applied locally at once; pushed when back online |
| Push rejected because the remote moved | Fetch, re-apply the outbox, retry |
| Hand edit on GitHub overlaps a pending Mac change | Merge on data; the pending change wins for that show only |
| Clone dirty, on another branch, or mid-merge | Sync pauses with an explanation; nothing is forced |
| PR mode, more changes while a PR is open | Commits are added to the same PR |
| PR closed unmerged | Reported; choose to reopen or discard |
| App quits mid-sync | Outbox is persistent and steps are repeatable; resumes at next launch |
| Private feed | Never written to the file |

## 8. Build and install

- **Android:** `./gradlew assembleRelease`, signed with a locally generated
  keystore, then `adb install -r` over USB or wireless debugging. The same key
  must sign every build so updates keep their data.
- **Mac:** build and run from Xcode, signed to run locally. No notarisation is
  needed on the machine that built it.
- **Where the work happens:** Android, schema and tools can be built and tested
  in cloud sessions. The Mac app needs Xcode, so it is developed in a session on
  your Mac, with a macOS CI runner as the safety net.

## 9. Later options for progress sync

Out of scope now (D4). If the gap becomes annoying, in increasing effort:

1. **One-way file.** The Mac publishes in-progress episodes and positions; the
   phone offers "continue from Mac". Makes listening activity public.
2. **Local network.** The two apps exchange positions directly when on the same
   Wi-Fi. Private and two-way; no GitHub involved.
3. **Phone writes with a token.** A fine-grained token scoped to the library
   repo. Two-way, at the cost of a credential on the phone.

## 10. Risks

| Risk | Mitigation |
| --- | --- |
| Two codebases drift apart | Shared schema, shared fixtures, parity tests in CI |
| Custom audio engine on the Mac (trim silence, voice boost) is hard | Ship with the standard player; add effects in phase 3; downloaded files first |
| Unauthenticated GitHub reads get throttled | Infrequent sync, ETags, back-off, REST fallback |
| Android sideloading rules change again | ADB path today; free limited-distribution account as fallback |
| SwiftData or Room slows down with a large library | Storage behind an interface; paging; indexes |
| Publisher feeds are messy | Corpus-driven parser tests; tolerant parsing; per-feed error state |
| A bad library file wipes the phone's library | Validation, "zero shows" guard, last-good state kept |
