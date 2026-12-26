# Architecture

This file describes what is built. The intended design, including what is not
built yet, lives in the "Architecture" chapter of [docs/plan.html](docs/plan.html).

## The big picture

- Two native apps with no shared code: `apps/android` (Kotlin/Compose, phase 1
  built) and `apps/apple` (Swift/SwiftUI, phase 2 built). No backend: each app fetches
  feeds and audio itself and keeps its data in its own database.
- One store between devices: a private `Sonic` folder in the owner's Google
  Drive holding eight kinds of JSON file (`subscriptions.json`, `saved.json`,
  `progress.json`, `history-<year>.json`, `playlists.json`, `bookmarks.json`,
  `digests.json`, `transcripts-<key>.json`). There is no
  GitHub sync; it was planned at first and withdrawn on 2026-12-18.
- The apps meet only at the **contract** in `schema/`: the file formats, the
  rules for reading, writing and merging, and fixtures that both apps' test
  suites run. `tools/` holds a Python reference implementation of the same
  rules, tested against every fixture, so the fixtures themselves are checked.

```
             schema/ (JSON Schemas, README rules, fixtures)
            /                    |                       \
  tools/ (Python reference)  apps/android tests      apps/apple (SonicKit) tests
   pytest runs every fixture  read fixtures by path   read fixtures by path
```

## The contract (`schema/`)

`schema/README.md` is the specification; read it before touching any sync
code. Points that differ from common practice:

- **Records are merged one by one, newest change wins, whole record.** A
  removal leaves a marker (`removed`) that beats older records and expires
  after 90 days. Ties are broken deterministically (marker first, then the
  greater canonical text by UTF-8 bytes), so both devices converge.
- **Canonical writing.** Files are written byte-for-byte deterministically:
  sorted keys, two-space indent, RFC 8785 string escaping and number form,
  timestamps as `YYYY-MM-DDTHH:MM:SS.sssZ`. Reading is tolerant (any RFC 3339
  time). Every number must be exactly representable as a double.
- **Unknown fields survive.** Readers ignore them, writers keep them, at every
  level, so an older app never strips a newer app's data.
- **Reading has four layers** (syntax, envelope/version, schema, rules), and the
  validity fixtures name the layer that must reject each invalid file.

Fixtures: `schema/fixtures/files` (with `manifest.json`), `canonical`,
`merge` and `ids`. Each manifest lists every case, and a test asserts that no
fixture file is missing from it.

- **A new kind of data gets a file of its own.** Bookmarks came after the first
  five files; the plan had put them inside `saved.json`. As `bookmarks.json` they cost
  one `Kind` in each implementation, and an app from before them leaves the file
  alone, since it only looks for the names it knows.

- **Digests travel one way.** What the Mac made of an episode by listening to it is a record
  of `digests.json`, stored whole as JSON on both platforms (`DigestEntity.recordJson`,
  `DigestRecord.recordJSON`), since it is made and replaced as a whole; that also keeps the
  fields a later version adds. Its transcript has a file of its own that no merge touches
  (`Kind.MERGED` leaves `transcripts` out): `DriveSync.sendTranscripts` on the Mac, fetched by
  `TranscriptRepository` and `Library.transcript` when it is opened. On the Mac an
  `EpisodeTranscript` whose address is `madeHere` is sent and one that is `madeElsewhere` never
  is: a device that sent back what it had fetched put an old text over a new one.

## The feed corpus (`fixtures/feeds/`)

The second contract between the apps: what reading a feed produces.
`fixtures/feeds/README.md` states the rules; `cases/` holds 32 synthetic feeds
with their expected normalised output, listed in `cases/manifest.json`, and
`normalised.schema.json` gives the output's shape. Points that differ from
common practice:

- **Synthetic, not copied.** The repository is public, so no real feed (whose
  show notes are the publishers' text) is committed. Each case copies the
  shape of something real feeds do, from a survey of 37 real feeds recorded in
  the README. Real feeds are checked by the **live check**, which downloads
  them on demand into the git-ignored `fixtures/feeds/live/`, in the same
  manifest format, so an app's parser test can run over them locally.
- **Small exact grammars.** Dates, durations, numbers and flags each have a
  closed grammar; anything outside it is `null`, never a guess. All grammars
  are ASCII-only.
- **Elements by namespace URI and direct child only**, first one wins; an
  element's text is all character data inside it.
- The item key is the Drive contract's `episodeGuid`, and the show id is the
  contract's show id, so a parsed feed maps straight onto synced records.

## Finding shows (`fixtures/directory/`)

The third shared contract: how search reads what it is given and what it gets
back. `fixtures/directory/README.md` states the rules for three readers, each
with its own cases:

- **The directory's answers** (`itunes/`): an iTunes Search API answer, from a
  search or a lookup, becomes `{"shows": [...]}` with every key present. A
  result needs `kind: podcast`, an integer-literal id and a web feed; repeats
  of an id or a feed are dropped. Answers are read with the Drive contract's
  strict JSON reader, so the platforms cannot disagree about duplicate keys or
  numbers.
- **Pasted text** (`links.json`): words, a feed address (by the same
  normalising rules as following), an Apple Podcasts show (by its directory id,
  from show and episode links alike), a Spotify show or episode, or a link
  Sonic cannot use.
- **Spotify pages** (`spotify/`): Spotify shares no feeds and its API needs a
  signed-in account, so a pasted Spotify link is answered by reading the show's
  name from its page's `og:title` (or, for an episode, from `og:description`)
  and searching the directory. Spotify's oEmbed endpoint gives the latest
  episode's title for a show, so it is not used.

White space in these rules is Unicode's `White_Space` property, spelt out in
the reference because Python's `str.strip` counts four more characters.

## Small shared rules (`fixtures/library-search/`, `library-sort/`, `episode-search/`, `show-skips/`, `chapter-skips/`, `show-folders/`, `listening-days/`, `listening-stats/`, `bookmarks/`, `opml-export/`, `sharing/`, `clips/`, `digests/`)

Rules both apps need to agree on, too small for a reference in `tools/`: each
folder has a README with the rule and one `cases.json` that both apps run.

- **`SearchTerms`** (`:core:model`, `SonicModel`): whether something in the
  library matches what was typed. Both sides are folded (marks, case, apostrophes,
  dashes) and every word must be found in some field. Folding costs far more than
  looking, so what is searched with every keystroke is kept folded (`SearchText`).
- **`LibrarySort`** (`:core:model`, `SonicModel`; `fixtures/library-sort/`): the order that
  shows, playlists and folders are listed in (recents, recently added, recently updated,
  alphabetical), and which way round. It sorts keys (`LibrarySortKey`, `LibrarySort.Key`):
  when something was added, last used and last updated, which each app looks up for itself. A
  show was updated when its latest episode came out, never at `changedAt`, which is sync's. The chosen order is
  each device's own setting and does not sync; what "recents" goes by, the history, does.
- **`EpisodeSearch`, `EpisodeFilter`, `MomentSearch`, `RecentSearches`** (`:core:model`,
  `SonicModel`; `fixtures/episode-search/`): which episodes of every show a search finds
  and in what order, what a filter lets through, bookmarks by their notes and
  transcripts by what is said, and the ten searches made last. A show's name alone finds
  the show and not its episodes.
- **`EpisodeTrim`** (`:core:model`, `SonicModel`): where a show's intro ends and its
  outro begins in an episode of a given length, and where an episode starts by
  itself. *Noticing* that playing has reached the outro is each player's own.
- **`ChapterSkips`** (`:core:model`, `SonicModel`; `fixtures/chapter-skips/`): which
  chapters a show's words mean (whole words, so "ad" is not in "Radio"), the ranges they
  make, and where an episode left inside one goes on. The words are a synced setting,
  `settings.skipChapters`, that came after the apps' tables. Neither got a column for it:
  it stays in `extrasJson` / `extrasJSON`, with the fields a version does not know
  (`SyncRecords.skipChapters`), so nothing migrates, and an app updated later finds the
  words it had been carrying. In the players a range is skipped when playing *reaches* it
  (`ChapterSkipper`, by ExoPlayer's messages, as for the outro; `Player` on the Mac, by the
  places the engine reports) or when an episode starts by itself inside it, and not when
  the listener asked for a place in it (`askedMs`). "Sleep at the end of the chapter" wins
  over a chapter to skip that begins there.
- **`ShowFolder`** (`:core:model`, `SonicModel`): a folder's name as it is kept, and
  which existing folder a typed name means ("news" joins "News"). A folder is **no
  record**: it is the `folder` its shows carry in `subscriptions.json`, so it exists
  while a show has it, and renaming it stamps every show in it. Both apps build the
  folders from the shows (`ShelvedShows`), list them among the shows that are in none
  (`ShelfItem`, sorted by `LibrarySort`), and change them with `moveToFolder` /
  `move(_:toFolder:)`, `saveFolder` and `removeFolder`, which stamp only the shows
  that move. One editor makes and changes them: its name and its shows together.
- **`ListeningDays`** (`:core:model`; `ListeningDay.days` in `SonicModel`): the
  stretches of `history-<year>.json` as days in the device's time zone, an episode
  once a day. The history page reads the latest 200 stretches and more on demand
  (`observeHistory`, `HistoryEntry.latest`), one more than it shows, to know whether
  the oldest day is whole. History keeps no titles, so an episode of a show no
  longer followed is named from a playlist or saved entry, or not at all.
- **`ListeningStats`** (`:core:model`, `SonicModel`; `fixtures/listening-stats/`): the
  history added up over a week, a month, a year or in all: a bar for each part of it, the
  shows by time, and the episodes heard and finished. The day a week starts on comes from
  the device's region. The stats pages read the whole history, which only grows by a row a
  stretch (`ui/stats/StatsScreen` over `observeHeard`; `StatsView`, with Swift Charts).
- **Exporting shows as OPML** (`Opml.write` in `:core:data`, `OPML.write` in
  `SonicLibrary`, each beside its reader; `fixtures/opml-export/`): the same library gives
  the same file from either app, so the order is by text folded as a search folds it, not
  the system's. A private feed's address is written with the listener's key in it, as the
  file would not bring the show back otherwise; nothing says which feeds are private, so
  both apps say so before a place is chosen (a dialog on the phone, the save panel's
  message on the Mac). The importers read folders as nothing but nesting.
- **`SharedEpisode`** (`:core:model`, `SonicModel`; `fixtures/sharing/`): the text and the
  link that sharing an episode, or a moment in it, hands to another app. Never the
  audio's or the feed's address: a private feed's hold the listener's own key.
- **`Clip`** (`:core:model`, `SonicModel`; `fixtures/clips/`): which stretch of an episode a
  clip is proposed with, how its ends move and take each other along, and its file's name.
  `ClipEditor` (`ui/clip` on the phone, `SonicPlayback` on the Mac) is what the sheet does:
  it cuts when a file is first needed, and what is heard is the file that is shared. The
  phone cuts with Media3's Transformer, straight from the stream (`TransformerClipMaker`),
  and hands the file over through a `FileProvider` that knows only `cache/clips`. The Mac's
  AVFoundation cuts files only, so `ClipMaker` fetches an episode that is not downloaded into
  the caches first, for as long as the sheet is open. Finished clips are kept for a day, as
  the app they went to may still be reading them.
- **`EpisodeDigest`** (`:core:model`, `SonicModel`; `fixtures/digests/`): when a digest's
  times hold (the audio here is as long as the audio it was made from, within two seconds),
  and how its ads join the ranges that `ChapterSkips` skips (`adding`).
- **`BookmarkedEpisodes`** (`:core:model`; `BookmarkedEpisode` in `SonicModel`):
  bookmarks by episode and as Markdown. A note is the owner's own Markdown and is
  written as it is; titles are escaped.

## Transcripts (`fixtures/transcripts/`)

Which of an episode's files is read, and what any of them says, as paragraphs with
maybe a start and a speaker: `TranscriptReader` in `:core:data` and `SonicLibrary`,
held to shared cases. The cases are made up, the rules come from real files (the
README lists what those do), and both ports were compared once on 13 real files, with
the same result to the byte. Points that differ from what one would expect:

- **A file's own content says what it is**, since its type is often wrong.
- **Captions are preferred to JSON**, which hosts write word by word, ten times the size.
- **Captions are joined into paragraphs**, since they are cut to fit a screen.
- **JSON is read with the Drive contract's strict reader**, so that both platforms agree
  on what is JSON at all ("[Music]" starts plain text).

The feed reader already gave every item's transcripts. What each app keeps is the
address of the one to read (`EpisodeEntity.transcriptUrl`; on the Mac a row of
`EpisodeTranscript`, as a new property on `Episode` would mean new versions of every
model related to it), and the paragraphs once it has been opened.

**Keeping something more of a feed** needs every feed read whole once, since a server
that answers "not modified" gives nothing to read. The phone's migration clears the
validators (`SonicDatabase.ReadFeedsAgain`); on the Mac `Refresher.feedVersion` does, so
that its migration stays additive. Raise either when the next such field comes.

## Credits (people, support links, recommended shows)

The feed reader gives every show's and episode's `podcast:person`s and `podcast:funding`s,
and the shows of a show's `podcast:podroll`. Both apps keep them as one JSON value
(`Credits`): a column of the show and of the episode on the phone (database version 6), a
row of `FeedCredits` on the Mac (`LibrarySchemaV6`; an empty episode key is the show's).
An episode's own people and links take the place of its show's when it is shown
(`Credits.orOf` / `or(of:)`), as the namespace says; the reader only reports.

Real podrolls hold addresses and no names, and the namespace's guids need a directory that
wants a key. So the list of recommended shows reads the *top* of each show's own feed as its
row comes into sight (`previewHead`): `fetchHead` stops at the first `<item`, and `FeedHead`
closes the elements it is in, so that the strict feed reader can read it.

## Plain `http://` addresses (`SecureAddress`)

Android and macOS refuse requests to plain `http://` addresses, and neither app asks for an
exception: every surveyed show can be had over https. Feeds still give plain addresses, and
hosts redirect to them. `SecureAddress` (`:core:model`, `SonicModel`) turns one into `https://`
wherever a publisher's address is fetched. What is stored and synced stays as the feed has it.

Audio needs it at every redirect too (the BBC's hosts answer over https and redirect to plain
addresses):

- **Phone:** `AudioClient`, for the player (through Media3's OkHttp data source) and for
  downloads. Its interceptor `SecureSteps` follows the redirects itself.
- **Mac:** `AVPlayer` follows redirects by itself and fails at a plain one. `AudioRoute` walks
  the redirects first and hands it the end of the way. That costs a start half a second or
  more, so it is done only for an address that is plain in the feed, and kept ten minutes.

An address with a port of its own (`http://host:8000/…`) is left as it is, and does not play.

## Voice boost (`fixtures/voice-boost/`)

One signal chain on both platforms (a high-pass, a presence filter, a slow gain towards
one level, a limiter), computed here rather than left to each system's effects, so it
does the same everywhere and can be tested: the cases are tones and the level they have
to come out at, which both apps make and measure. `VoiceBoost` in `:core:playback` and
`SonicPlayback`; what puts it into the player is each platform's (below).

## Spotlight (Mac, `SonicLibrary/Spotlight.swift`)

`SpotlightIndexer` runs from launch and listens to the store's `catalogueChanges` bell, as
the app's own search counts it. Some seconds after a change it reads every followed show and
episode title, makes one digest per show, and tells Spotlight only of the shows whose digest
differs from the last one told (kept in the defaults). A show and its episodes are one
*domain* in the index, replaced and removed together. A mark over all digests is kept inside
the index (its client state): when macOS has thrown the index away the mark is gone, and
everything is told again. `SpotlightIndexer.version` is raised when the same library is to be
told differently.

A chosen result reaches `AppDelegate.application(_:continue:restorationHandler:)`, which
brings the library window back if it was closed and opens the page. The test host never runs
the indexer: it has the app's bundle id, and would replace the owner's index with its own.

## Themes (`fixtures/themes/`)

The plan's six palettes are in code in both apps (`ui/theme/Palettes.kt`, `Sonic/Palette.swift`)
and in `palettes.json`, which the tests of both compare them with. The tests also hold every
pair of text and surface to WCAG AA (4.5 to 1); that check darkened the accents of light Ember
and light Moss a little, in the plan too.

- **Phone:** `SonicTheme(look)` makes a Material `ColorScheme` of a palette (`colorScheme()`).
  A palette has twelve colours and Material more roles, so the rest are mixed from their
  neighbours; a role left out would show Material's purple. `ColorScheme.onBlack()` is true
  black: only the page turns black. `MainActivity` draws nothing until the choice is read, or
  the wallpaper's colours would flash first.
- **Mac:** `Appearance` holds the choice. `.themedWindow` sets the tint, the link colour and
  the row height for a window, `.themedPage` the page behind a detail page. The sidebar, the
  toolbar and the player bar are glass, which takes its colour from what is behind it.
  With some `transparency` the pages have no background at all, and `WindowBackdrop`, behind the
  split view, has the page's colour over the blurred desktop (`pageOpacity`). So nothing in a
  page may cover something with a background: it would show as a slab. `.buttonStyle(.link)` is blue
  whatever the tint: use `.themedLink`.
- A look is a device's own and does not sync.

## The Spotify import (`fixtures/spotify-import/`)

The import exists twice: `tools/`' `spotify_import/` (a terminal app that writes
files) and the Mac app's `SonicSpotify` (which writes to the library). What they
must agree on is a contract with cases, as for feeds: how titles fold and how
alike two are (`titles.json`), which directory result a show is (`shows.json`),
which feed item a saved episode is (`episodes.json`), and how a page of the
Spotify library is read (`library/`). The Python matching is the reference.

Three decisions behind the rules: a wrong match is worse than none, so an exact
title always beats a near one and near titles must have the same numbers ("Part
1" is not "Part 2"); case folds letter by letter, since no two platforms' case
folding functions agree; and similarity is `difflib`'s with `autojunk` off, which
is simple enough to port exactly.

## The app icon

One mark on both platforms: a sound wave whose tallest bar, in coral, is the
place you are at, on the Tide palette's teal. Five pills, 7 dp wide and 10 dp
apart, 14, 29, 45, 22 and 11 dp tall, centred on Android's 108 dp canvas; the
Mac's 1024 px canvas has them at 14 px to the dp. Three places draw it, by
hand, and change together:

- **Mac:** `apps/apple/Sonic/AppIcon.icon`, an Icon Composer document: two flat
  white SVGs and `icon.json`, which colours them. macOS adds the glass and makes
  the dark, clear and tinted looks; `icon.json` sets a dark background, and for
  the last two dims the wave so that the playhead still leads. There is no
  `AppIcon` in the asset catalog. `AppInfoTests` checks that the built app has it.
- **Android launcher:** `ic_launcher_foreground.xml` (also the themed icon) and
  `ic_launcher_background.xml`, joined in `mipmap-anydpi/ic_launcher.xml`. The
  launch screen uses it too.
- **Android status bar:** `ic_notification.xml`, the same bars in one colour.

To see a change without building, render it with the tool inside Icon Composer
(renditions `Default`, `Dark`, `ClearLight`, `ClearDark`, `TintedLight`,
`TintedDark`):

```bash
"$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" apps/apple/Sonic/AppIcon.icon --export-image --output-file /tmp/sonic-icon.png --platform macOS --rendition Default --width 256 --height 256 --scale 2
```

## Tools (`tools/`)

A uv-managed package, `sonic-tools` (Python 3.13), one CLI with subcommands.

| Module | Role |
| --- | --- |
| `kinds.py` | Per-file layout: collections, record keys, sort order, timestamp fields |
| `canonical.py` | Strict reader and canonical writer |
| `timeutil.py` | Tolerant RFC 3339 reading, canonical formatting, ms truncation |
| `validate.py` | The four reading layers; returns valid / invalid (with layer) / newer |
| `merge.py` | The reference merge, first-connect mode and the empty-library guard |
| `ids.py` | Show ids: podcast:guid, or UUIDv5 of the feed URL |
| `discovery.py` | The reference for `fixtures/directory/`: reading directory answers, classifying pasted text, reading Spotify pages |
| `feeds/` | The reference feed reader: `values` (the date, duration, number, flag and URL grammars), `reader` (bytes to the normalised feed), `live` (the live check), `cli` (`feeds read`, `feeds live`) |
| `spotify_import/` | `auth` (PKCE, loopback; the sign-in link goes to a callback), `spotify` (paged API client), `directory` (iTunes Search, throttled, answers read by `discovery.read_directory`), `feeds` (fetching, then the reference reader, so matched episodes get the apps' keys), `matching` (pure matching rules, candidate ranking, `FeedSource`), `session` (`ImportSession`: the import's state and every choice a review can make), `run` (the batch run: a session run straight through), `tui` (the Textual review app), `output` (OPML, playlist file, report) |
| `cli.py` | Argument parsing and logging setup; subcommands may live in their own module and register themselves (`spotify_import/cli.py`) |

Conventions: network access is passed in (an `httpx.Client`, a fetch
function, a sleep or clock function), so tests run offline with `respx` and
fake clocks. Logs go to stderr through `logging` (`-v` info, `-vv` debug);
results go to stdout. Every file the tools write for the apps is validated
against the contract before it is written.

The Spotify import has two front ends over one `ImportSession`. The plain
run (`run_import`, `--plain`, or whenever stdin or stdout is not a terminal)
takes each best match. The review app (`tui.py`, Textual) runs the same
session step by step on four screens: sign in, matching, review (Shows, Saved
episodes and Log tabs; leave out, pick another candidate, search again, paste
a feed address, open in Spotify), write. The session keeps every directory
result, weak ones included, how each feed was chosen, and what was left out;
changing a show's feed rematches its saved episodes. It knows nothing of
screens, and takes its library and directory as protocols, so tests drive it
with fakes (`tests/spotify_fakes.py`). Network calls in the app run in thread
workers that report back with `call_from_thread`; the session guards its
state with one lock. While the app runs, `run_tui` sends `logging` to the Log
tab, since anything printed would scribble over the screen. Textual is only
imported on that path.

Commands, from `tools/`: `uv run pytest`, `uv run ruff check .`,
`uv run ruff format .`. The review app's tests drive it headless with
Textual's pilot; they wait for what a worker hands back (`until` in
`tests/test_spotify_tui.py`), never for a fixed time.

## Android app (`apps/android/`)

Gradle 9.9.4 (wrapper checksum-pinned), AGP 9.5.3 with **built-in Kotlin**
(no `kotlin-android` plugin; AGP compiles Kotlin itself), Kotlin 2.5.0,
Compose BOM 2026.12.00, versions in `gradle/libs.versions.toml`.

| Module | Kind | Role |
| --- | --- | --- |
| `:app` | application | `SonicApplication` (logging, `AppContainer`, starts the downloads' upkeep and the refresh schedule), `MainActivity` (single activity; opens a show from a notification; refreshes when stale), `ui/SonicApp` (Navigation 3 shell: Home, Library and Downloads tabs; Show, Episode, Player, Up Next, Playlist and Settings pages; the episode actions sheet), `refresh/` (`Refresher`, `RefreshWorker`, `RefreshScheduler`, `NewEpisodeNotifier`), `sync/` (`SyncCoordinator`, `GoogleDriveAccess`, `SyncWorker`, `SyncStore`), `battery/` (`BackgroundAccess`), `ui/sync` (Settings' Drive section, the first-merge dialog, Home's card), `ui/home`, `ui/library` (Shows and Playlists tabs), `ui/show`, `ui/player`, `ui/upnext`, `ui/playlist`, `ui/downloads`, `ui/settings`, `ui/episode` (actions sheet), `ui/components` (episode rows, the shared reorderable list, artwork, `SonicIcons`), `ui/theme`; `download/` (`DownloadWorker`, `Downloads`), `settings/` (DataStore) |
| `:core:playback` | Android library | `PlaybackService` (Media3 `MediaSessionService` + ExoPlayer), `PlaybackRecorder`, `PlayerConnection` (the app's `MediaController`), `SleepTimer`, casting (`Speakers`, `SpeakerPlayer`, `CastSpeakers`) |
| `:core:data` | Android library | Room database (`db/`), `FeedFetcher` (OkHttp), `LibraryRepository` (follow, unfollow, refresh, OPML import), `ListeningRepository` (progress, history, playable episodes), `QueueRepository` (Up Next), `PlaylistRepository` (playlists and playlist-file import), `download/` (`DownloadRepository`, `EpisodeDownloader`, `AutoDownload`), `sync/` (`DriveSync`, `LocalSyncData`, `SyncRecords`, `SyncCache`, `CorrectedClock`), `opml/` |
| `:core:feed` | Android library | `FeedReader`: the Kotlin port of the reference feed reader, on Android's XML pull parser |
| `:core:sync` | Kotlin (JVM) | The Drive file rules: strict JSON, canonical writer, validation, merge |
| `:core:drive` | Kotlin (JVM) | `DriveApi` and `DriveRestClient`: Drive's REST API v3 over OkHttp (folder, list, download, multipart create, update, bin, about), typed `DriveException`s, Google's clock from the Date header; test fixtures hold `InMemoryDrive` |
| `:core:directory` | Kotlin (JVM) | Search: the readers of `fixtures/directory/` (`DirectoryAnswer`, `SearchInput.classify`, `SpotifyPage`), `ItunesDirectory` (rate-limited by `RateWindow`, answers cached), `WebSpotifyPages`, `OkHttpWebClient` and `ShowFinder`, which turns an input into a `SearchOutcome`. Logs to `java.util.logging` as `sonic.search`, as `:core:drive` does |
| `:core:model` | Kotlin (JVM) | `PodcastId`, `FeedAddress` (typed addresses, as the Mac and tools/ read them) and `Text` (Unicode `White_Space` and ASCII-only case rules, which Kotlin's `trim()` and `lowercase()` are not) |

Data flow today: a typed or imported address goes to `LibraryRepository`,
which fetches with `FeedFetcher`, reads with `FeedReader` and stores shows and
episodes in Room in one transaction; screens observe Room through `Flow`s in
small view models (`ui/*`), so every change shows up without reloading.
Screens are stateless composables fed by those view models, which is what the
Robolectric tests render. Wiring is by hand in `AppContainer` (no DI framework).

Search (`search/ShowSearch`, `ui/search`): the Search tab sits between
Library and Downloads. `SearchViewModel` turns the field's text into requests
and runs them through `transformLatest`, so a newer keystroke cancels the
search before it (350 ms after typing settles; at once on the keyboard's
search key or when the tab reopens with text). The text itself lives in
`SonicShell` (`rememberSaveable`), like Home's open groups, so it survives
switching tabs. `ShowSearch` (one per process, in `AppContainer`) holds what
outlives the tab: following a found show runs in the app's scope through
`LibraryRepository.subscribe`, and `FollowedShows` says which results are in
the library (by feed address, or by the id search recorded when the feed has
moved). A result opens `ShowPreviewKey`, read with
`LibraryRepository.preview`; nothing is stored until Follow. Following the
first show from search asks for notifications as following anywhere does.

The same tab searches the library (`core/data/search/LibrarySearch`, one for each search
page). It observes one query of every episode (without the notes, which are most of a
row) with what the filters ask about, and keeps titles folded, so a keystroke reads no
database and playback's saves fold nothing again. Transcripts are read once, after the
rest, since they are long. `SearchViewModel` hands it words only: a pasted link means one
show, which the directory finds. `LibraryResults` lays the kinds out by scope with the
directory's shows last, leaving out the ones the library has unless they were followed
right there. What the tab was at (`SearchPlace`: text, scope, filter) lives in the shell.
A search is kept as recent (`SettingsRepository.recentSearches`) when a result is used or
the search key is pressed.

Home: "Continue listening" is a flat list (`observeInProgress`); "New from
your shows" is `LibraryRepository.observeRecent` (episodes still in their
feeds, published in the last `RECENT_DAYS` = 30 days, undated ones by first
seen; no row limit) grouped by `ui/home/ShowGroups.groupByShow` into one
`ShowGroup` per show, ordered by each show's newest episode. An open group
lists up to `SHOW_GROUP_EPISODE_LIMIT` (10) episodes, then "All episodes"
(the show page). Which groups are open is not the view model's: a tab's view
model and its saved state go when the tab is left, so `SonicShell` keeps the
set of open show ids (`rememberSaveable`, saved as a list) and passes it down.

Searching a list (`ui/components/PullDownSearch`): `PullDownSearch` wraps a list
with a search field that is out of sight until the list is pulled past its top, or
its app-bar button (`PullDownSearchButton`) is tapped. Its nested-scroll connection
sits between the list and any `PullToRefreshBox` around it, so a pull brings the
field out first and only what is left refreshes. `rememberSearchedListState` keeps
the whole list's place apart from the results'. Library (all three tabs at once),
a show and a playlist use it; what matches is `SearchTerms`. The shell
(`SonicShell`) consumes the window insets it pads for: a screen's own top bar would
otherwise leave room for the status bar a second time.

Sorting Library (`ui/library/Sorting.kt`): a `LibraryListing` is the order chosen
(`SettingsRepository.librarySort`) with when everything was last heard
(`ListeningRepository.observeLastHeard`), and sorts shows, folders and playlists by
`LibrarySort`. The database answers "last heard" from the history, a table that playback's
saved places never touch, so the query runs again only after a stretch of listening. When a
show was last updated (`LibraryRepository.observeLastUpdated`) comes from the episodes, which
every check writes to, so `libraryListings` asks for it only while that order is chosen. The
history has a stretch once it has ended, so what began to play last is added to it
(`lastStarted`); it is not taken back at a pause, or the show would drop and rise again.
`SortRow` is the first row of the Shows and Playlists lists and scrolls away with them.
A folder's page has the same order; pickers (folders, playlists) stay by name.

Playback flow: a row's play button, or Play on the episode page, calls
`PlayerConnection.play(EpisodeRef, startAtMs?)` (a tap on the row itself
opens the episode page; Up Next keeps tap to play), which sends a
media item holding only the encoded id (`MediaIds`: the 36-character show id,
`/`, the episode key). `PlaybackService`'s session callback resolves it through
`ListeningRepository.playable`: audio URL, metadata for the notification,
resume position (0 once played, and never within the show's intro) and the show's
own settings (`ShowSettings`). While a show is in the player the service follows
its settings and the general speed as flows (`followShow`, `take`), so a change
from the player, the show's page or sync counts at once; `AppContainer.rememberSpeed`
decides whether a speed chosen in the player is the show's or the general one.
`OutroSkip` asks `Places` to be told where the outro begins, which happens
only when playing gets there; the service then finishes the episode as at its end
(`finishAtOutro`) without seeking there, which for a stream would need the network.
Player events feed
`PlaybackRecorder` (pure Kotlin, no Media3 types): position every 15 s, on
pause, on every seek (a jump made while paused has no later save) and before
an episode still playing is replaced; played at its end; one history entry
per stretch of listening of 10 s or more, in wall-clock seconds. The service
needs the app's repositories but cannot depend on `:app`, so the
`Application` implements `PlaybackEnvironment.Provider`. The sleep timer is a
process-wide `StateFlow` the screens set and the service acts on (Sonic runs
in one process). The service is exported, as Media3 requires, but
`onConnect` accepts only Sonic and trusted system controllers.
`PlayerConnection` connects in `MainActivity.onStart` and releases in
`onStop`; playback continues in the service. A connection released before it
finished is dropped quietly, and a failed one is retried by the next command
(its controller builder is a parameter, so tests can make it hang or fail).
`MissingFileRecovery` (a player listener in the service) answers "file not
found" on a `file://` item by resolving the episode again: once a download is
removed the library gives the stream, and playback goes on from the same
position. Player errors are logged under `sonic.player`, and reach the screens through the
controller: `PlayerState.problem` says why (`PlaybackProblem`, by what can be done about
it) once an error has lasted 0.7 s (`LastingProblem`), so that one that is mended at once
does not flash. After an error the player is idle: `playAgain` prepares it before playing.

Casting (`Speaker.kt`, `SpeakerPlayer`, `CastSpeakers`): the service has two outputs, the
phone's ExoPlayer and, while casting, a `SpeakerPlayer`. An `Output` is a player with
everything that listens to it (recorder events, `OutroSkip`, `ChapterSkipper`, `SyncedPlace`);
one is attached at a time, and `player` is that one's. `followOutput` watches
`Speakers.output`, and `moveTo` hands the episode over: it looks the episode up for the other
output first, saves its place as when another episode takes over, sets it on the new player,
and only then gives that player to the session, so no screen sees a player without it. The
phone's own playback is the same with and without casting.

- A speaker fetches the audio itself, so it is given `PlayableEpisode.streamUrl`, never a
  downloaded file; a plain `http://` address is walked to its end over https first
  (`AudioClient.forSpeaker`), as a speaker follows redirects its own way.
- `SpeakerPlayer` is Sonic's own Media3 player (`SimpleBasePlayer`) over the small `Speaker`
  interface. Media3's `CastPlayer` was not used: it never says that an episode ended or failed,
  and is empty until the speaker has loaded.
- `Places` says when playing reaches a place. ExoPlayer knows (`PhonePlaces`); for a speaker it
  is looked at twice a second (`SpeakerPlaces`), under a wake lock the service holds while a
  speaker plays, since no ExoPlayer does.
- A speaker speaks up only when something changes, so where an episode is when it stops comes from
  `Speaker.status`, which keeps the last known place. One that gives up in the middle of an episode
  is given it once more from there; only then, or at the same place again, is it an error.
- `CastSpeaker` is all there is of Google's SDK. Google Play services finds the speakers and
  carries the commands, and the receiver is Google's own, which needs no registration. Without
  Play services `Speakers.isAvailable` stays false and there is no button.
- Chosen the phone, an episode plays on there; with the speaker lost it waits, paused
  (`SoundOutput.Phone.goesOn`).
- From Android 17 the button opens the system's list (`SystemOutputs`): an app that looks for
  speakers itself needs a permission for the local network there. `MediaTransferReceiver` in the
  manifest puts the speakers in that list.
- **One device looks after an episode on a speaker.** All connected devices hear the same, so
  an episode carries a note with its device's name (`sonicOwner` in the media's `customData`;
  `EpisodeOnSpeaker` here, `OwnerNote` in `SonicCast`). Taking over puts another entry for the
  episode into the queue *ahead* of the one that plays, with the new name: it is never played, and
  every device is told. Whoever reads another name, or finds another episode there, lets go without
  stopping it. Otherwise both would record the listening and both start their own Up Next at the end.
- A speaker is asked for its place every five seconds while it plays: it can be slower than the speed
  it says, and the SDK's guess goes by that speed.
- Tests: `FakeSpeaker` in `:core:playback`'s test fixtures; `PlaybackServiceSpeakerTest` runs the
  real service with it.

Sound (`SoundSettings`, from Settings through `PlaybackEnvironment.sound`): trim silence
is Media3's own silence skipping; voice boost is an audio processor
(`VoiceBoostProcessor`) that `SoundRenderersFactory` puts ahead of it. The processor is
always in the chain and hands the sound on untouched while it is off, so switching it
needs no new audio track. An outro is still caught when silence jumps over its start.

Up Next is the `queue` table, local to the device (decision D8); every change
rewrites it in one transaction, so positions stay dense and an episode is in
it at most once. When an episode ends, the service takes the first entry that
can play (`takeNextPlayable`), unless the sleep timer stops at the end of the
episode; starting an episode takes it out of the queue. Playing a playlist
plays its first playable episode and puts the rest at the front of Up Next
(`QueueRepository.playNextAll`), ahead of what was already queued.

Playlists are records of `playlists.json`: every change, to the name or the
items, stamps the playlist's `changedAt`; deleting leaves a removal marker.
Items cache the episode's details (the contract's episodeCache), and
`ListeningRepository.playable` falls back to that cache (`cachedEpisode`: a
copy that knows the audio address first, a playlist's before the saved one),
so an imported playlist plays episodes of shows that are not followed. What a
new item or saved entry caches comes from `detailsToCache` (`EpisodeCache.kt`):
the library's copy, else an earlier one, feed address and date included, so
such an episode keeps its details in every list it joins. A playlist file is checked with `:core:sync`'s `Validator` and
imported by id: again changes nothing unless the file is newer; imported
playlists are stamped with the import time; the file's `removed` list is
ignored.

Bookmarks (`BookmarkRepository`, `ui/bookmarks`) are records of `bookmarks.json`, keyed
by an id of their own, with the episode's details cached as a saved episode has them
(`cachedEpisode` asks them last). One dialog, in the shell, makes and changes them:
screens hand it a `BookmarkDraft`, which holds the episode and the moment of the tap,
since the player may be on the next episode by the time the note is written.

Transcripts (`core/data/transcripts`, `ui/transcript`): `TranscriptRepository.get`
fetches the file when the page is first opened. The page is told the paragraph being
said, not the position, so it is drawn again only when that changes.

Digests (`DigestRepository`, `DigestFiles`, `DigestInPlay`) are what the Mac made of episodes;
the phone only reads them. `PlaybackService.followSkips` joins a digest's ads to the ranges that
`ChapterSkipper` leaves out, and says in `DigestInPlay` (process-wide, as `SleepTimer`) which ads
and chapters hold for the audio in the player; the screens show that and decide nothing. The
length it goes by is the measured one (`measuredMs`): a `SpeakerPlayer` answers `getDuration` with
the feed's claim until the speaker has found out. A transcript that the Mac made is fetched from
Drive by `SyncCoordinator.madeTranscript` when it is opened, and kept as the publisher's are.

Download flow: `Downloads.download` (in `:app`) records the request
(`DownloadRepository.request`) and enqueues one unique WorkManager job per
episode, constrained to an unmetered network when Wi-Fi only is on.
`DownloadWorker` runs `EpisodeDownloader`, which streams to `<file>.part`,
resumes with an HTTP Range request when the job runs again (WorkManager stops
jobs after about ten minutes or when the network goes), checks the size, then
renames the file into place. The worker reaches the repository through
`DownloadEnvironment.Provider` on the `Application`, as the playback service
does. `Downloads.start`, run from `SonicApplication.onCreate`, reconciles
records with files, reschedules unfinished downloads (and all of them when
Wi-Fi only changes), and removes played downloads when that setting is on.
After a refresh, `Downloads.afterRefresh` fetches new episodes as each show's
`autoDownload` says, or the default in Settings. `playable` prefers a finished
file. Settings are a Preferences DataStore in `:app`, local to the device.

Refresh flow: every check goes through `refresh/Refresher` (in `:app`),
whatever starts it: pull to refresh (Home and Library), `MainActivity.onStart`
when the last check is over 30 minutes old, or `RefreshWorker`, a periodic
WorkManager job that `RefreshScheduler` keeps in step with the interval
setting (`ExistingPeriodicWorkPolicy.UPDATE`, so restarts do not push the next
run back; interval 0 cancels it). A mutex lets one check run at a time; a
second request is dropped, and `Refresher.refreshing` drives every screen's
indicator. `LibraryRepository.refreshAll` checks four feeds at a time. After a
check, `LibraryRepository.newEpisodes` keeps the episodes first seen and
published in the last week (or undated): they go to automatic downloads and,
for background checks only, to `NewEpisodeNotifier` (framework
notifications, one per show tagged by show id, a group summary for two or
more, tap opens the show through `MainActivity.EXTRA_PODCAST_ID`). A show's
`notifyNewEpisodes` and `autoDownload` (synced, set in the show's settings)
override the Settings defaults. The notification permission is asked once,
when the first show is followed (`AskForNotificationsOnce`); after that the
Settings switch asks again or opens the system page.

First run (`ui/onboarding`): `SonicApp` reads `Settings.onboardingDone`
(DataStore) and shows `OnboardingScreen` until it is set, then the shell
(`SonicShell`); nothing shows while the flag loads, so neither flashes. Step
1 imports OPML and playlist files through the shared `rememberFilePicker`
(`ui/components/FilePicker`) and follows by address; `OnboardingViewModel`
runs them in the app's scope, so finishing mid-import does not cancel it. `LibraryViewModel` does the same for its imports, following
and new playlists: view models use `viewModelScope` only to observe.
Step 2 asks for the notification permission (and marks it asked, so
`AskForNotificationsOnce` stays quiet), the battery exemption and Samsung's
list, reading each state again on resume.

Battery step (`battery/BackgroundAccess`): Android's battery optimisation
exemption is asked with `ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` (the
permission is declared with `tools:ignore="BatteryLife"`: Sonic is installed
by hand, outside Play's policy) and read back with
`PowerManager.isIgnoringBatteryOptimizations`. Samsung's sleeping apps cannot
be read or changed by an app; Sonic opens the "Never sleeping apps" list with
Samsung's documented deep link (`com.samsung.android.sm.ACTION_OPEN_CHECKABLE_LISTACTIVITY`,
package `com.samsung.android.lool`, `activity_type` 2, declared under
`<queries>`), and counts opening it as done. Home's card asks for both in
turn (`rememberBackgroundStep`); Settings has both rows.

Chapters (`core/data/chapters/ChaptersRepository`, `core/model/Chapter`):
one cached row per episode in the `chapters` table (database version 3),
holding Sonic's own compact JSON of the list and where it came from (`JSON`,
`EMBEDDED` or `NONE`). `ensure` fetches the podcast:chapters file the feed
names (`EpisodeEntity.chaptersUrl`; parsed with `org.json`, `toc: false`
left out, only web links kept), when an episode is played (the service) or
its page opens; an empty or failed fetch is stored as `NONE` and tried again
after a day. The playback service reads chapters inside the audio file from
the tracks' metadata (`EmbeddedChapters`: Media3's `Chapter` entries, ID3
CHAP in MP3 and QuickTime chapters in M4A) and `saveEmbedded`s them unless
the JSON file gave some. `Chapters` (in `:core:model`) holds the navigation
rules: the chapter at a position, previous (restart unless within 3 s of
its start) and next. The player screen shows the label, a segmented
scrubber (`ChapterTrack`), previous and next chapter buttons and a sheet;
the episode page lists them. "End of chapter" sleep: the service polls the
position against the next chapter's start (recomputed after a seek), fades
out, and pauses; in the last chapter it is the episode's end.

Skips (`core/playback/SkippingPlayer`): ExoPlayer fixes its skip lengths at
build time, so the media session wraps it in a `ForwardingPlayer` that reads
the lengths from Settings (`PlaybackEnvironment.skipLengths`) on each skip;
the notification's skip buttons are rebuilt with Media3's numbered icons
(5, 10, 15, 30; a plain arrow otherwise) when the setting changes.

Episode page (`ui/episode/EpisodeScreen`, `EpisodeViewModel`): combines the
library's episode and show, progress, saved state, download, and
`ListeningRepository.playable` (whether audio is known, and the cached details
of an episode outside the library). `ShowNotes.format` turns the feed's notes
into an `AnnotatedString`: `fromHtml` (plain text keeps its line breaks), then
only http, https and mailto links are kept, bare addresses are linked, and
timestamps (h:mm:ss or m:ss, not clock times like "10:30 am", not past the
end) become `LinkAnnotation.Clickable`s that play from that second. Saved
episodes (`SavedRepository`, `saved` table) stamp `savedAt` and `changedAt`,
cache the episode's details, and leave a removal marker on unsave.

Rules worth knowing before changing `:core:data`:

- **A refresh is not a change.** Only following, unfollowing and a feed moving
  (a permanent redirect or `itunes:new-feed-url`) set `PodcastEntity.changedAt`.
  Titles, artwork and episodes are caches; if both devices stamped them on
  every refresh they would keep overwriting each other through Drive.
- **Removal markers** live in one table, `removals` (kind, key1, key2,
  removedAt), for every keyed Drive file. Unfollowing writes one; following
  again deletes it.
- **A refresh writes over the show as it is, not as it was.** The feed takes a while
  to arrive, and settings, folder, sync or unfollowing can change the row meanwhile;
  `LibraryRepository.updateShow` reads it again in the transaction that writes.
- **Unknown Drive fields** are kept per record in `extrasJson`, ready for sync.
- **Progress writes skip repeats**: saving the same position and played state
  again writes nothing, so a paused player does not produce changes for sync.
- **Episodes stay** when they drop out of their feed (`inFeed = false`), so
  progress and saves still point at them; `firstSeenAt` is kept across
  refreshes and drives "new".
- **Downloads and Up Next are local**: neither table syncs; each device
  chooses what to keep offline and what to play next.
- **Refresh results list the new episodes** (`RefreshResult.newGuids`, newest
  first): automatic downloads and notifications pick from them, after the
  one-week rule. Following a show stores its whole back catalogue but
  downloads and notifies nothing.
- **A show's choices are a change**: `setShowChoices` stamps the
  subscription's `changedAt` (they sync), unlike a refresh.
- The Room schema is exported to `core/data/schemas/`: commit every change.
  Database version 2 added `downloads`, version 3 `chapters`, version 4 `bookmarks` version 5 `transcripts`, version 6 `creditsJson` on shows and episodes and version 7 `digests`, each by an
  `AutoMigration`; `SonicDatabaseMigrationTest` runs each step against the
  exported schemas.

Drive sync flow (plan, "How sync works"). `SyncCoordinator` (app) owns when
and whether; `DriveSync` (`:core:data`) owns one run; `DriveRestClient`
(`:core:drive`) owns HTTP; `GoogleDriveAccess` owns tokens. One run, per Drive
file (`subscriptions`, `saved`, `progress`, `playlists`, `bookmarks`, one `history-<year>`
per UTC year): list the folder; take Drive's copy from `SyncCache` when its
MD5 is unchanged, else download it; validate (a newer file or an unreadable
one is reported as a `SyncIssue` and that file is skipped, the others go on);
fold in any duplicate copies; snapshot the database as a document
(`LocalSyncData`, through `SyncRecords`); `Merge.merge`; apply the result in
one transaction; upload if it differs from Drive's copy, after validating our
own bytes; put duplicates in the bin.

Rules worth knowing before changing sync:

- **Apply skips what changed mid-sync.** A snapshot keeps each key's
  canonical text; apply writes only keys whose merged state differs, and
  skips any key whose current row no longer matches the snapshot (the player
  saved a position meanwhile). The report's `deferred` makes the coordinator
  queue another sync.
- **A show's feed details stay local.** Applying a subscription record keeps
  this device's title, author and artwork when it has them; they are caches
  each device fills from the feed, and taking the record's copy would make
  every refresh and sync overwrite each other. A record with a new `feedUrl`
  clears the conditional-request validators and queues a refresh.
- **Unknown fields** go to `extrasJson` with the known ones taken out at every
  level (a show's `ids` and `settings` included); writing lays the known
  fields back over them. A file's unknown top-level fields live in
  `SyncCache` (`top-<name>`), since no table holds them.
- **Writes that change nothing Drive carries cost no request.** A change
  (Room's invalidation of the synced tables, debounced 30 s) queues
  `SyncWorker` (WorkManager: network required, exponential back-off from a
  minute). That sync first compares `LocalSyncData.fingerprint()` with the
  last sync's, so sync's own writes and a refresh's bookkeeping end there. One
  that finds another sync running retries later.
- **A sync's fingerprint is of what it dealt with**, not of the database when
  it ends (`SyncReport.fingerprint`): `DriveSync` digests each file's side as
  it was read, or as `apply` left it, in the same transaction. A change made
  while the files upload is therefore not in it, and the next sync sends it.
  With something `deferred` there is none.
- **The first merge with a folder only runs in the foreground.** Background
  syncs need `SyncState.firstSyncDone`; until then Settings and onboarding
  offer "Finish connecting". Both sides holding data stops at a preview
  (`DriveSync.preview`) and `FirstMergeDialog`, unless the preview adds
  nothing to either side, when it merges without asking.
- **The clock only moves forward.** Repositories stamp changes with
  `CorrectedClock`, which adds Google's lead over the device (from the Date
  header, 2 s or more) and never returns less than before. A device found
  ahead is left alone: moving it back could make a new change look older than
  the same device's previous one.
- **Order of a refresh:** `Refresher` calls `beforeRefresh` (sync) inside its
  lock, so shows followed elsewhere are checked too; opening the app syncs
  first in `MainActivity` and the refresh then skips its own sync.
- **Sign-in:** Play services' `AuthorizationClient` with `drive.file`. The
  token is kept in memory until Drive answers 401 (`clearToken`, one retry
  with a fresh token, then `SignInRequired`). A background sync never shows
  Google's screen; it records `SyncProblem.SIGN_IN` and Settings offers
  "Sign in again". Disconnecting clears the folder, the cache and the token;
  the library stays. It never calls `revokeAccess`: Google ends every client's
  sign-in in the project with it, the Mac's included. As Google then remembers
  the consent, turning sync on and signing in again ask for the account
  (`Prompt.SELECT_ACCOUNT`), and a silent renewal names the connected one
  (`setAccount`), or it could be for another account's Drive.
- **The player follows sync.** `SyncCoordinator.synced` reaches
  `PlaybackService` through `PlaybackEnvironment`; `SyncedPlace` moves a paused
  episode to the library's place. Media3 reports that as a seek like any other,
  so `isOwnJump` keeps it from the recorder. `PlaybackServiceSyncTest` runs the
  real service and ExoPlayer over a real database.

`:core:feed` runs Android's own `KXmlParser`, which is more permissive than XML
in five ways the contract forbids; `FeedXml` checks them: references to
forbidden characters, duplicate attributes, content after the root, a
document that ends inside an element, and unnormalised whitespace in
attribute values. The reader decodes bytes itself before parsing, as the
contract says.

- **SDK levels:** minSdk 36 (Android 16, the owner's phone, decision D7),
  compileSdk 37.2 (the Compose libraries require 37.1 or later), targetSdk 37.
- **Contract tests:** test tasks get the system property `sonic.repoRoot` (the
  repository root) and read the shared fixtures directly: `:core:model` the id
  vectors, `:core:sync` every file, canonical and merge fixture, `:core:feed`
  every feed case, plus `fixtures/feeds/live/` when the live check has filled
  it (skipped otherwise, as in CI). Android-library tests run on Robolectric,
  so `:core:feed` exercises the phone's own XML parser.
- **Logging:** Timber, with `LogCategory` tags `sonic.app`, `sonic.sync`,
  `sonic.feed`, `sonic.player`, `sonic.downloads` (the same categories the Mac
  app will use). Debug builds log everything; release builds log info and
  above to Logcat. There is no crash reporting or remote logging.
- **Signing:** `app/build.gradle.kts` reads an untracked
  `keystore.properties`; when present, debug and release are both signed with
  that key (needed for Drive sign-in and in-place updates). Without it, debug
  uses the SDK debug key and release is unsigned.
- **Quality gates:** Spotless + ktlint (official style, trailing commas),
  Android lint with warnings as errors (also over `:core:model` through the
  `com.android.lint` plugin), Kotlin warnings as errors. Compose UI is tested
  on the JVM with Robolectric (`@Config(sdk = [36])`) and the v2
  `createComposeRule`.
- **Backup:** off. Synced state comes back from Drive; the rest is a cache.
  Sync's cache of Drive files is in `noBackupFilesDir/drive-sync`.

Commands, from `apps/android/`: `./gradlew spotlessCheck test lint
assembleDebug assembleRelease`; `./gradlew spotlessApply` to format. In AGP 9
`test` runs the debug unit tests only. `scripts/android.sh` wraps these for
the owner's machine (next section).

## Mac app (`apps/apple/`)

Xcode 27, Swift 6 language mode, macOS 27 deployment target (decision D7:
the macOS in use). Two parts:

| Part | Kind | Role |
| --- | --- | --- |
| `SonicKit/` | Swift package (tools 6.0, macOS 15 / iOS 18 minimum, so CI and a later iOS target can use it) | Everything that is not UI. `SonicModel`: `PodcastID`, `Instant`, `ExactString`, `FeedAddress`, `UserAgent`, `SonicLog`, and `package` text helpers (`UnicodeText`: trimming and collapsing by Unicode `White_Space`). `SonicSync`: the Drive file rules (strict JSON, canonical writer, `Timestamps`, `Kind`, `Normalise`, `Shapes`/`Schemas`, `Validator`, `Merge`), a port of `:core:sync`. `SonicFeed`: the feed reader (`FeedText` decoding, `FeedXML` on Foundation's `XMLParser`, `FeedValues`, `FeedReader`), a port of `:core:feed`. `SonicLibrary`: the library in SwiftData (`Schema`, `LibraryStore`, `Library`, `Queries`), `URLSessionFeedFetcher`, `OPML`, `FeedPreview` (a show read without following it), `Refresher`, and what lists show (`Presentation/`: `EpisodeState`, `EpisodeSummary` and `EpisodeIndex`, `ShowGroups`, `Formatting`, `ShowNotes`). `SonicDirectory`: search (`DirectoryAnswer`, `SearchInput`, `SpotifyPage`: the readers of `fixtures/directory/`; `ItunesDirectory`, `WebSpotifyPages`, `URLSessionWebClient`, `ShowFinder`). `SonicPlayback`: the player (`Player`, `PlayerEngine` and `AVPlayerEngine`, `ListeningRecorder`, `PlaybackSettings`, `SleepTimer`, `NowPlaying`). `SonicDrive`: Google Drive (`DriveAPI` and `DriveRestClient`, a port of `:core:drive`; `SignIn/`: `GoogleAccess`, `OAuthClient`). `SonicSignIn`: what signing in through the browser takes, whatever the service (`LoopbackReceiver` told by a `SignInService`, `ProofKey`, `FormEncoding`, `KeychainSecretStore`). `SonicSpotify`: the Spotify import (`FoldedTitle`, `Matching`, `LibraryPage`: the readers of `fixtures/spotify-import/`; `SpotifySignIn`, `SpotifyClient`, `SpotifyClientStore`, `SpotifyImport` with its `ImportShow`s and `ImportEpisode`s) and saving episodes there (`SpotifySaves`, `SpotifyAccess`, `SpotifySaving`). `SonicDigest`: listening to episodes (`DigestMaker`, `AppleSpeech`, `AppleModel`, `AdFinder`, `Subjects`, `DigestWriter`). `SonicCast`: Google Cast speakers (`CastSpeakers`, `CastSpeaker`, `CastClient`, `CastMessage`, `NetworkLink`). `SonicLibrary/Sync/`: `DriveSync`, `LocalSync`, `SyncRecords`, `SyncCache`, `CorrectedClock`, `SyncCoordinator`, `SyncState`. `SonicDriveTestSupport` holds `InMemoryDrive`; `SonicWebTestSupport` a web server inside `URLSession` (`HandlerURLProtocol`) and a Keychain in memory. `SonicTestSupport` finds the repository root for the tests |
| `Sonic.xcodeproj` + `Sonic/` + `SonicTests/` | App target and hosted Swift Testing target | `SonicApp` (scenes: the library `Window`, the Spotify import's `Window`, the `MenuBarExtra`, Settings; `SonicCommands`, `PlaybackCommands`, `AppDelegate`), `AppModel` (the shared state), `RootView` (`NavigationSplitView`: `Sidebar`, a `NavigationStack` in the detail pane, the player bar below both), `HomeView` (`HomeRows`, `ShowGroupHeader`), `ShowView`, `EpisodeView`, `UpNextView`, `SavedView`, `DownloadsView`, `Playlists/` (`PlaylistView`, `PlaylistsSection`, `AddToPlaylistMenu`, `PlaylistNameSheet`), `FollowSheet`, `SettingsView`, `Player/` (`PlayerBar`, `MiniPlayer`, `PlayerControls`: transport, scrubber, chapter, speed and sleep menus, `SpeakersList`), `Search/` (`SearchModel`, `FollowedShows`, `SearchView`, `DirectoryShowRow`, `FollowButton`, `ShowPreviewView`), `Sync/` (`SyncSetup`, `DriveSyncSection` in Settings, `SyncNotice` on Home, `SyncText`), `Spotify/` (`SpotifyImportModel`, `SpotifyImportView` with its start page, `SpotifyReviewPage`, `SpotifyResultPage`, `SpotifySettingsSection`, `SpotifyText`), `Components/` (`Artwork` with `ArtworkLoader`, `EpisodeRow`, `EpisodeListRow`, `EpisodeStateMark`, `EpisodeLookup`, `EpisodeActions`: `PlayButton`, `EpisodeMenu`, `PageLinks`: `EpisodeTitleLink`, `ShowNameLink`), `AppInfo` (version and the `generatedBy` header, `sonic-mac/<version>`) |

Points that differ from common practice:

- **The project file is written by hand** and uses Xcode 16's synchronized
  folders (`PBXFileSystemSynchronizedRootGroup`, objectVersion 77): a file
  added under `Sonic/` or `SonicTests/` is in its target with no project
  edit. Object ids are readable (`5E00…0030` is the app target). The shared
  scheme `Sonic` builds the app and runs `SonicTests`; SonicKit's tests run
  with `swift test`, not through the scheme.
- **Strings are compared exactly.** Swift's `String` equality and hashing use
  canonical equivalence, so every key (JSON object keys, record keys, feed
  item keys) is an `ExactString` (UTF-8 bytes), which also gives the
  contract's code point order. Text processing runs on `unicodeScalars`, and
  every `Regex` uses `.matchingSemantics(.unicodeScalar)` (CR LF is one
  `Character`).
- **Time is `Instant`**, whole milliseconds since 1970 with hand-written
  proleptic Gregorian arithmetic: Foundation's Gregorian calendar turns
  Julian before 1582, and `Date`'s doubles are not exact milliseconds.
- **Numbers** keep their literal (`JSONNumber`): an integer literal is
  compared exactly (2⁵³ + 1 is not a double), and doubles are written with
  Swift's shortest round-trip digits laid out as ECMAScript does
  (`EcmaNumber`).
- **The XML parser is fenced in.** `FeedXML` hands libxml2 UTF-8 text with
  the declaration's encoding rewritten to UTF-8, tracks namespace prefixes
  (libxml2 accepts an unbound prefix), and removes a well-formed external
  DOCTYPE before parsing (with one present, libxml2 drops `&nbsp;` silently
  where the reference fails). windows-1252 and Latin-1 are decoded by hand
  (Apple maps windows-1252's five unassigned bytes instead of failing).
- **Concurrency:** the package is in Swift 6 mode with complete checking; the
  app target uses Xcode 26's defaults (`SWIFT_DEFAULT_ACTOR_ISOLATION =
  MainActor`, approachable concurrency). Static `Regex` values are
  `nonisolated(unsafe)` (they are immutable).
- **Signing:** "Sign to Run Locally" (`CODE_SIGN_IDENTITY = -`), no team, App
  Sandbox with outgoing and incoming connections (incoming only for Google's
  and Spotify's answers on 127.0.0.1) and the files the owner picks, hardened runtime. Entitlements come from build settings
  (`ENABLE_APP_SANDBOX` …), not an `.entitlements` file.
- **Contract tests** are parameterised Swift Testing tests over the
  manifests (one test case per fixture), reading `schema/fixtures` and
  `fixtures/feeds` in place; the live-feed test is enabled only when
  `fixtures/feeds/live/manifest.json` exists. The app's hosted tests read
  `schema/` too (Debug builds carry a read-only file exception for that).
- **Logging:** `SonicLog` holds one `os.Logger` per category, subsystem
  `io.github.digster.sonic`, the same category names as Android's tags.

### The library (`SonicLibrary`)

The Mac's counterpart of `:core:data`, with the same records and the same
rules, so Drive sync can map one database onto the other field by field.

- **SwiftData, versioned from the start.** `LibrarySchemaV1` holds `Show`,
  `Episode`, `ListeningProgress` and `Removal`; `LibrarySchemaV2` adds what
  playback keeps (`HistoryEntry`, `QueueEntry`, `Download`, `ChapterSet`), and
  `LibrarySchemaV3` saved episodes and playlists (`SavedEpisode`, `Playlist`,
  `PlaylistItem`), `LibrarySchemaV4` bookmarks (`Bookmark`), and `LibrarySchemaV5`
  transcripts (`EpisodeTranscript`), `LibrarySchemaV6` credits (`FeedCredits`), `LibrarySchemaV7` digests (`DigestRecord`) and `LibrarySchemaV8` what Spotify was told of (`SpotifySave`); each reuses the earlier versions' classes
  unchanged.
  `LibraryMigrationPlan` lists the versions with a lightweight stage between
  them, so each change is an explicit stage (`ListeningTests` and `SavedTests`
  move real version 1 and 2 files). The store is
  `Sonic.store` in the app's container (`ModelContainer.library()`); tests use
  `.inMemory` or `.file(url)`. Times are `Int64` milliseconds, as on the phone
  (`Date` cannot promise exact milliseconds); keys are unique by `#Unique`
  (`showID`; `showID` + `guid`; `kind` + `key1` + `key2`; `entryID`;
  `playlistID`; `playlistID` + `showID` + `episodeGuid`).
- **Rows that name an episode have no relationship to it.** History, Up Next,
  downloads, chapters, saved episodes and playlist items are keyed by show id
  and episode key (`EpisodeRef`, compared by UTF-8 bytes) and outlive the
  episode row; a relationship to `Episode` would also change version 1's
  `Episode`. Lists find their episodes by key, all at once (see
  `EpisodeLookup` under "The app's screens").
- **Episodes of shows not followed** (`EpisodeCache.swift`): a playlist item
  and a saved entry keep a copy of the episode's details (the contract's
  episodeCache, `CachesEpisode`). The library's copy comes first, then
  `cachedDetails`: any playlist's copy, then the saved one, the first that
  knows the audio address winning (`EpisodeCache.best`). `playable`,
  `requestDownload`, `setPlayed` and every list go through it, so an imported
  playlist plays, downloads and shows without following anything.
  `detailsToCache` fills a new copy from the library, else from an earlier
  copy, so the feed address goes along and the show can be followed later.
- **Saved episodes** (`Saved.swift`, the phone's `SavedRepository`) stamp
  `savedAt` and `changedAt`; unsaving leaves a `saved` removal marker. Several are
  saved in one go, each `savedAt` a millisecond before the one ahead of it, so
  Saved keeps their order; `changedAt` is the same now for all.
- **Bookmarks** (`Bookmarks.swift`, the phone's `BookmarkRepository`) carry the
  episode's details too. `BookmarkRequest` (the app's sheet) holds the episode and the
  moment of the click, as the phone's `BookmarkDraft` does. Exporting them is why the
  sandbox may write the files the owner chooses (`ENABLE_USER_SELECTED_FILES`).
- **A show's own settings** (`ShowSettings.swift`): a change stamps the
  subscription, the same settings again do not, and values are brought within the
  contract's limits, since a file outside them is refused whole.
- **Playlists** (`Playlists.swift`, the phone's `PlaylistRepository`): one
  playlist is one record for sync, so any change to its name or items stamps
  its `changedAt`, and an edit that changes nothing does not; deleting leaves a
  `playlists` marker. Positions are dense, and an edit moves the rows it has
  rather than deleting and inserting them (the same unique key twice in one
  save). A reorder is given as the whole order, not row numbers, so a change
  that lands meanwhile cannot move the wrong episode (`PlaylistOrder`). A
  playlist file is checked with SonicSync's `Validator` and imported by id:
  again changes nothing unless the file's copy is newer; imported playlists are
  stamped with the import time; the file's `removed` list is ignored; fields
  this version does not know are kept in `extrasJSON`.
- **Removal markers** are written with `markRemoved` and dropped with
  `clearRemoval` (`LibraryStore`), inside the same save as the change.
- **Listening** (`Listening.swift`, the phone's `ListeningRepository` and
  `QueueRepository`): `Library.playable` gives the player a
  `PlayableEpisode` (the downloaded file if it is still on disk, else the
  enclosure; resume at the saved position, at 0 once played; the show's
  speed and `EpisodeTrim`), `saveProgress` and `setPlayed` write progress, `recordListening`
  adds a `HistoryEntry` (`device` `mac`, a lowercase random UUID). Up Next
  is `QueueEntry` rows rewritten densely in one save on every change; the
  order rules are pure functions (`QueueOrder`), and `takeNextPlayable` drops
  entries that cannot play instead of stopping at them. Downloaded files live
  in `DownloadFolder` (`Downloads` in Application Support), named by the
  record.
- **Downloads** (`Downloads.swift`, the phone's `DownloadRepository`;
  `Downloader.swift`, its `Downloads` and `EpisodeDownloader`): the library
  keeps the records (`requestDownload` starts a failed one over and leaves a
  finished one), names files as the phone does
  (`<show id>-<24 hex of SHA-256 of the key>.<ext>`), picks automatic
  downloads after a check (each show's `autoDownload`, else Settings; only
  episodes published within 7 days; `latest` takes the newest), finds
  played downloads to remove (played after the download was asked for) and
  reconciles records with files at launch. `Downloader` (`@MainActor
  @Observable`) runs `URLSession` download tasks two at a time with Sonic's
  user agent; `DownloadDelegate` moves the file into place inside
  `didFinishDownloadingTo` (the session deletes it afterwards), refuses error
  statuses and `text/html`, and hands the outcome to the transfer's
  continuation. Network failures are tried three times, with the task's
  resume data. Progress is in memory only (`progress`), changing at most once
  a percent. `Refresher.afterCheck` and `Player.onFinished` hook automatic
  downloads and the played clean-up in; `AppModel.start` wires them.
- **Progress is keyed by strings and linked by a relationship.** It outlives
  the episode (unfollowing deletes episodes, `.cascade` from `Show`) and can
  arrive before the show is followed, so its key is the show id and episode
  key; `Episode.progress` (`.nullify`) links it to the row when there is one,
  and `storeEpisodes` relinks waiting progress on every follow and refresh.
  Screens read `episode.progress` with no join.
- **`Episode.listedAt`** is `publishedAt ?? firstSeenAt`, stored and indexed,
  because Home's window and order need it in the database (`Episode.recent`).
- **One writer.** `Library` (a `Sendable` class) fetches with a
  `FeedTransport` and parses with `FeedReader` off any actor, four feeds at a
  time (`inParallel`), then hands plain values to `LibraryStore`, a
  `@ModelActor` that owns every write. Each store method reads, changes and
  saves (or rolls back) with no `await` inside, so calls never interleave.
  Screens read the same container through `@Query` on the main context,
  which SwiftData updates after each save. The fetch descriptors screens use
  live in `Queries.swift`, so the tests check the very predicates on screen.
- **Writes that change nothing write nothing.** Setting a SwiftData property
  marks the row changed even when the value is equal, and every changed row
  is saved and announced; `AssignsChanges.assign` sets only what differs, so
  refreshing an unchanged feed saves nothing. `setProgress` skips repeats.
- **The phone's change rules**: following, unfollowing (with a
  `subscriptions` removal marker; following again deletes it) and a feed
  moving (permanent redirects only, or `itunes:new-feed-url`) stamp
  `Show.changedAt`; a refresh does not. Episodes that leave their feed stay
  with `inFeed = false`; `firstSeenAt` is kept across refreshes.
- **Fetching** (`URLSessionFeedFetcher`): an ephemeral session with no URL
  cache (so a 304 reaches the library instead of a cached body), no cookies,
  the user agent `Sonic/0.1 (podcast app; macOS)`, conditional requests, a
  64 MB cap while streaming, and a task delegate that records each redirect's
  status to tell a move from a detour.
- **Refreshing** (`Refresher`, `@MainActor @Observable`): one check at a
  time (a second request is dropped), the interval and the last check in
  `UserDefaults` (the Mac's own), a periodic check through
  `NSBackgroundActivityScheduler` while Sonic runs, and a check at launch when
  the last one is over 30 minutes old. `beforeCheck` syncs with Drive first,
  so shows followed on the phone are checked too.
- **Show notes** (`ShowNotes`) are read by a small forgiving HTML reader into
  `NoteBlock`s (paragraphs, headings, list items, quotes, and `moment`s: paragraphs
  that start with a timestamp) of `AttributedString`, not by WebKit's HTML import,
  which is main-thread only and may fetch what the notes point at. What feeds use
  as spacing (empty paragraphs, `<br><br>`, a lone `&nbsp;`) makes no block, and a
  short bold line above something is a heading. Only http, https and mailto links
  are kept; bare addresses are linked. The episode page draws the blocks with
  `NotesText`, one `NSTextView` (so a selection can run across paragraphs) laid out
  by `NotesLayout`; `attributed` joins them for short summaries.

### Search (`SonicDirectory`)

- **Three readers held to `fixtures/directory/`** (on Android, the same
  readers live in `:core:directory`): `DirectoryAnswer` (an
  iTunes Search API answer, read with SonicSync's strict JSON reader),
  `SearchInput.classify` (what the search field holds) and `SpotifyPage` (a
  Spotify page's `og:` tags). The tag scanner and the link splitter work on
  UTF-8 bytes: every delimiter is ASCII, so a combining mark after `/` or `·`
  cannot hide it as it would inside a `Character`.
- **`ShowFinder`** turns a `SearchInput` into a `SearchOutcome`: words search
  the directory (two characters at least), an Apple Podcasts link is looked
  up by id, a Spotify link's page is read for the show's name and that is
  searched for (`Origin.spotify` carries the name and publisher so the window
  can say so), a feed address passes through, and anything else becomes a
  message. It takes a `PodcastDirectory` and `SpotifyPages`, so tests run it
  on canned answers (`FakeWeb`).
- **`ItunesDirectory`** is an actor: answers are kept for the session (48,
  oldest dropped first), requests are spaced by a `RateWindow` (20 a minute,
  Apple's guidance; a wait cancelled because the person typed on gives its
  place back), and the storefront is the Mac's region (`US` when it has
  none). `+` in a term is sent as `%2B`: `URLComponents` leaves it, and the
  API reads it as a space.
- **Errors say what to do** (`DirectoryError.kind`: offline, busy for 403,
  429 and 503, unreadable, failed); the window shows the message as it is.

### Playback (`SonicPlayback`)

The Mac's counterpart of `:core:playback`. A Mac app plays in its own
process, so there is no service and no controller connection: one `Player`
(`@MainActor @Observable`, owned by `AppModel`) is what every screen, the
menu bar and Now Playing talk to.

- **`Player`** holds what the screens show (`episode`, `isPlaying`,
  `isBuffering`, `position`, `duration`, `speed`, `sleepTimer`, `problem`) and
  every control (`play(_:startAt:)`, `playOrPause`, skips, `seek`,
  `setSpeed`, `setSleep`, `playNextInUpNext`, `close`, `restore`,
  `prepareToQuit`). What plays is the library's answer (`Library.playable`).
  Starting an episode takes it out of Up Next; at the end, the first
  playable Up Next entry starts unless the sleep timer waited for that end.
  A start lookup that loses to a newer one is dropped (a generation count).
  `play(through:)` plays a list: its first episode now, the rest at the front
  of Up Next, queued behind the player's other writes so the first episode's
  end always finds them. An episode starts at `PlayableEpisode.startAtSec` (past
  the show's intro); a `time` event that passes the outro's start while playing,
  with no seek between, ends it as the engine's `ended` does. `setSpeed` keeps the
  speed for the show when it has its own, else in `PlaybackSettings`;
  `followShowSettings` takes up settings changed on the show's sheet or by sync.
- **`PlayerEngine`** is the audio under it: load (paused, at a start
  position), play at a rate, pause, seek, volume, unload, and `EngineEvent`s
  back (status, duration, time twice a second, ended, failed).
  `AVPlayerEngine` is the real one: one `AVPlayer`, Sonic's user agent on
  streams (`AVURLAssetHTTPUserAgentKey`), the `.spectral` time-pitch
  algorithm, KVO and notifications through Combine on the main queue (so
  handlers run on the main actor), and a start position reached by a seek
  that a `play` waits for. Tests drive `FakeEngine` instead.
- **Trim silence** (`PauseFinder`, `EditList`). AVPlayer cannot leave out sound, but it
  plays an edited episode: `PauseFinder` goes through a downloaded file for its pauses
  (an hour takes a second or two, so nothing is kept) and builds an `AVComposition`
  without their middles. The episode starts whole; the edited one takes over at a pause
  it shortens, where that cannot be heard, or at once when nothing plays or on a seek.
  Only the engine knows: every time it gives or takes is a place in the *episode*, by
  way of `EditList`. An item that has just taken over says 0 until its seek is done;
  `arriving` keeps that from anyone. If the edited one fails, the whole one goes on. A
  stream is not all there to go through, so it is not trimmed.
- **Voice boost** (`VoiceBoostTap`) is an `MTAudioProcessingTap` on the item's audio mix,
  for files and streams. Its `process` runs on the audio system's thread: no locks, no
  allocation; settings and the gain cross over in `Atomic`s.
- **`ListeningRecorder`** is the phone's `PlaybackRecorder` as a value type:
  each call returns the writes it wants (`ListeningEffect`): progress every
  15 s while sound plays, on pause, on every seek and when an episode still
  playing is left; played at the end; one history entry per stretch of 10 s or more.
  The stop the engine reports at the very end belongs to the end (it never
  saves the episode back as unplayed). `Player` hands the writes to the
  library through `SerialWork`, a queue that runs them in order off the main
  actor, and `flush`es it before quitting.
- **A missing download** (removed after playing) fails in AVFoundation with a
  generic error, so the engine checks the file itself (`isGone`); the player
  then asks the library again, which gives the stream, and plays on from the
  same place.
- **Settings** (`PlaybackSettings`, `UserDefaults`): skip back 5–60 s (15),
  skip forward 10–90 s (30), and the last speed chosen, which a show's own
  speed overrides when its episode starts. `Speed` keeps 0.5× to 3× in steps
  of 0.1. The sleep timer (`SleepTimer`) counts minutes on the wall clock
  and fades the last 10 s, or waits for the episode's end.
- The episode played last is kept in `UserDefaults` and comes back paused
  when Sonic opens (`restore`).
- **Chapters** (the phone's rules): `Chapter` and `Chapters` (the chapter at
  a place, its end, next, and previous with a 3-second restart window) live
  in `SonicModel`; `ChapterCodec` (SonicLibrary) reads podcast:chapters
  files (`toc: false` left out, web links only) and Sonic's compact cache
  encoding; `ChapterSet` caches one row per episode (`json`, `embedded`,
  `none`, the last tried again after a day). `Library.ensureChapters` fetches
  the file through the feed transport once; `AVPlayerEngine` reads chapters
  inside the audio (`loadChapterMetadataGroups`) and sends them as an event,
  kept unless the file gave some. The player shows the cached chapters at
  once and the file's when they arrive; the end-of-chapter sleep timer's stop
  is fixed when it is set and after a seek, so crossing into the next chapter
  does not move it, and in the last chapter it is the episode's end.
- **Now Playing** (`NowPlaying`, macOS): follows the player with
  `withObservationTracking` and writes `MPNowPlayingInfoCenter`'s info only
  when something shown changed or the place jumped (the system moves the
  place on from the rate); the artwork comes through the app's
  `ArtworkLoader`, and its `MPMediaItemArtwork` handler is made outside the
  main actor because the system calls it from its own threads.
  `MPRemoteCommandCenter` handlers (`@Sendable`, each hops to the main actor)
  play, pause, skip by the lengths in Settings (also for next and previous
  track: the F7 and F9 keys and headphone presses), seek and change speed.

### Speakers (`SonicPlayback/Speakers/`, `SonicCast`)

Google has no Cast kit for Mac apps, so Sonic speaks the protocol itself
(`docs/casting-from-the-mac.md` has it, and what real speakers do). In layers, each tested
against a fake of the one below:

- **`SoundOutputs`** is where the sound comes out: the list, connecting, and one switch after
  another. It hands the episode over with `Player.move(to:goesOn:)`, or puts one that is on the
  speaker already in the player with `Player.takeOver` (only while nothing plays here). It
  remembers the speaker, so that opening Sonic again finds an episode it left playing.
- **`SpeakerEngine`** is a `PlayerEngine` beside `AVPlayerEngine`, with the rules of the phone's
  `SpeakerPlayer`. The player's skips, sleep timer and saves go by the places an engine reports,
  so they are the same on a speaker. An engine says whether it `playsFiles` (else the library
  gives the stream) and which `rates` it has. Nothing is sent to a speaker before Play.
- **`Speaker` and `Speakers`** are what playback expects of one; `SonicCast` has Google's:
  `CastSpeakers` (Bonjour, `NWBrowser`), `CastSpeaker` (what it is doing, whose episode it is,
  losing it and getting it back), `CastClient` (one connection: answers matched to questions, the
  heartbeat), `CastMessage` (the wire format) and `NetworkLink` (TLS). The tests put
  `FakeReceiver` in the place of the last: a speaker in memory with several devices on it.

Points that are easy to break:

- **Until a command is answered the state is what was asked for** (`wantedPlace`,
  `wantedPlay`), each with its command's number; a jump can take 20 seconds.
- **A place is guessed from the last word and the clock, but only for as long as the speaker may
  be silent.** The clock goes on while the Mac sleeps, and hours would be added on waking. The
  speaker is asked every five seconds (begun by a status, or by `load` when "playing" came before it
  knew the episode as its own), and the guess uses the pace it was seen to keep
  (`learnPace`), as a real one falls short of the speed it is asked for.
- **An end that came while nobody could hear it** (`endedUnheard`) marks the episode played and
  starts nothing: opening the lid in the morning must not make a speaker talk.
- **One volume control for two volumes** (`VolumeControl`, `SoundOutputs.volume`): Sonic's own on
  this Mac (`Player.setVolume`, kept in `PlaybackSettings`), or the speaker's. The player gives the
  engine the square of what was chosen, times what the sleep timer leaves of it: nothing else may
  set the engine's volume, or one would undo the other.
- **The Mac may sleep** (the owner's choice), so there is no power assertion. `SoundOutputs` holds
  an activity that allows it and only keeps macOS from slowing Sonic down (App Nap).
- **The certificate of a speaker is not checked**, as nobody a Mac knows signs it. A stranger on
  the network who poses as a speaker would learn the address of an episode played on it.
- **The local network needs a permission** that macOS ties to the signature:
  `Signing.xcconfig` signs to run locally unless `Signing.local.xcconfig` (git-ignored, from
  `scripts/mac.sh sign`) names a certificate. `Sonic-Info.plist` has the two keys for it. The
  test host gets `NoSpeakers`, so tests never ask.

### Listening to episodes (`SonicDigest`)

What the Mac makes of an episode: a transcript, a summary, chapters, and where the ads are. All
of it is made on this Mac, by macOS's speech recognition (`SpeechTranscriber`, an hour in about
half a minute) and its language model (`FoundationModels`). `DigestMaker` runs one episode at a
time: the audio (the download, or a copy fetched into the caches by `AudioFetcher` and removed
again), `AppleSpeech`, then `AdFinder`, `Subjects` and `DigestWriter`, then
`Library.saveDigest`. Both models are behind protocols (`SpeechRecognition`, `TextModel`), so
tests say what is heard and answered.

**The model is asked little, and rules decide.** Tried on real episodes, it was good at some
things and useless at others, and the design follows that:

- **Ads.** Asked for the ads of a whole episode, it took 21 minutes of one *about* infomercials
  for ads. So `AdCues` (a web address, an offer, "sponsor") say where to look, the model says
  which lines around such a place are ads, rules put the edges right, and the model is asked once
  more of each whether a sponsor paid for it. Without a cue nothing is ever an ad. Every doubt
  keeps the episode.
- **Chapters.** Asked where chapters begin, it named five in a minute and none for the next ten.
  `Subjects` divides the episode by its words alone (TextTiling: where the minutes before and
  after a line share the fewest words), and at ads; the model only takes notes on each part, and
  then names all parts in one question, since asked one by one it repeats itself.
- **Plain text, not structures.** The guardrails that let a transcript through whatever it is
  about hold for plain-text answers only; asked for a `@Generable` it refuses the news. So
  answers have a small format, read tolerantly (`AdFinder.ranges`, `DigestWriter.titles`).
- **Without the model** (Apple Intelligence off, or a language it does not know) there is still a
  transcript.

To judge a change of a rule or a question, listen to a real file and read what comes of it:
`SONIC_LISTEN=/path/episode.mp3 swift test --filter LiveListening` (and `SONIC_LISTEN_ABOUT` for a
text file with the title and notes).

**In the player**, `Player.useDigest` takes up a digest once the engine has said how long the
audio is, and only if that fits (`fixtures/digests`): its ads are marked and, with Skip Ads on,
join `ChapterSkips`; its chapters stand in when the publisher gives none. `skippedAd` is the way
back after a skip, for ten seconds of listening.

### Drive sync (`SonicDrive`, `SonicLibrary/Sync/`)

The phone's design ("Drive sync flow" and the rules under it, above) with the
same names, so the two read side by side: `DriveSync` owns one run,
`LocalSync.swift` (extensions of `LibraryStore`) the snapshots and applying,
`SyncRecords` the mapping, `SyncCoordinator` when and whether. What differs:

- **One actor turn applies a merge.** `applySync` reads the whole table again,
  compares it with the snapshot (skipping what changed meanwhile), looks up
  every row it will touch, then writes, in one save. All look-ups come before
  the first write: a fetch over a context full of unsaved rows goes through
  them all, which made a first download of 5,000 records take 7 s, now 1.7 s.
- **Changes are heard at the source.** Every write goes through
  `LibraryStore.saving`, which rings `syncedChanges` (a `ChangeBell`) when a
  synced table was touched; sync's own saves pass `fromSync` and do not ring.
- **The bell also counts.** A run compares the count before it with the count
  after its fingerprint is taken; if it moved, something changed during the
  run and may not have been sent, so no fingerprint is kept and another sync
  follows. A fingerprint alone would take that change for sent.
- **Text is compared as bytes** (`ExactString` in `KeyState`; `assign` has
  overloads for `String`), or a decomposed "é" would never replace a composed one.
- **When it runs:** `AppModel.start` (`.launch`), `Refresher.beforeCheck`
  (`.refresh`), 30 s after the last change, on coming back to the front when
  the last attempt is over 5 minutes old (a Mac app stays open for days), and
  before quitting. Nothing runs for a Mac app that has quit, so
  `AppModel.prepareToQuit` saves the player's place, then
  `SyncCoordinator.prepareToQuit` sends what is unsent, within 5 s; the windows
  hide at once. Failures that may pass retry after 1, 2, 4… minutes, up to an
  hour. A problem only the owner can solve (`SyncProblem.needsOwner`) stops
  everything but `.launch` and `.manual`.
- **Sign-in** (`GoogleAccess`, an actor): the owner's Desktop client file gives
  the id and secret (nothing else in it is trusted, its addresses included);
  the browser opens at Google with PKCE; `LoopbackReceiver` (an `NWListener` on
  127.0.0.1, any free port) takes the one request that carries this sign-in's
  `state` and answers every other with a 404. The client and refresh token are
  one item in the login Keychain, read when first needed; access tokens stay in
  memory, and one renewal serves every request waiting. An `invalid_grant`
  forgets the refresh token.
- **Disconnecting never revokes** the access at Google: revoking one client's
  token ends every client's in the project, the phone's included.
- **The player follows sync** (`Player.catchUpWithLibrary`, from `onSynced`): a
  paused episode moves to the library's place, without recording that as a
  change. For the same reason `ListeningRecorder.leaving` saves only an episode
  that was playing. The phone's `SyncedPlace` and `PlaybackRecorder` do the same.
- **Tests:** `DriveSyncTests` runs two devices over one `InMemoryDrive`;
  `DriveRestClientTests` and `GoogleAccessTests` run the real clients over a
  stub `URLProtocol` (`HandlerURLProtocol`), the sign-in through the real
  loopback port. The app's tests and previews get `SyncCoordinator.offline`.

### The Spotify import (`SonicSpotify`)

- **`SpotifyImport`** (`@MainActor @Observable`, as `Player` is) is the port of
  `session.py`: it reads the library once, then looks each show up in the
  directory, one after another (the directory's limit makes more at once
  pointless), and reads the feeds of shows with saved episodes, four at a time.
  All of it goes on while the owner reviews. `ImportShow` and `ImportEpisode` are
  observable objects of their own, so a row redraws only for its own news.
- **Late answers lose.** Each show counts its searches and its choices, and an
  answer that finds the count moved is dropped: a slow directory never undoes
  what the owner picked. A search brings results to pick from, and takes a close
  match only while no feed is chosen.
- **Nothing reaches the library before `importSelection`**, which follows the
  shows (`Library.follow`, four at a time) and makes the playlist
  (`Library.createPlaylist(named:source:holding:)`) with each episode's details,
  since its show may not be followed. Drive sync hears of both as of any change.
- **Sign-in** (`SpotifySignIn`): PKCE without a secret, the one scope
  `user-library-read` (saving episodes asks for its own, below), any free port (Spotify compares only the path of a
  loopback address, so the registration with port 8888 serves the terminal import
  too). The token is used and forgotten; only the client id is kept, in the
  Keychain (`SpotifyClientStore`). `next` pages are followed only on Spotify's API
  and redirects not at all, since requests carry the token.
- **One directory for the app:** `AppModel.live` gives the search field and the
  import the same `ItunesDirectory`, so both stay within one limit. The import
  asks for one show at a time, so a search in between waits a few seconds at most.
- **The window** is a `Window` scene of its own, closed at launch. Its state
  (`SpotifyImportModel`) lives in `AppModel`, so closing it in the middle of a
  review loses nothing.

### Saving and following on Spotify too (`SpotifySaves`)

- **What is to be sent is worked out, not queued** (`Library.unsentSaves(since:)`,
  `unsentFollows(since:)`): the episodes saved and the shows followed since the owner turned it
  on, without those that have a `SpotifySave` (a show's has an empty episode key). So one
  saved offline, or on the phone and brought by Drive sync, is found the next time `send()` is
  called: after a save, a follow, a sync, a check for new episodes, and at launch.
  `SpotifySave` is local; the phone has no Spotify of its own.
- **Finding an episode** (`SpotifyClient.find`) goes by the import's rules the other way round
  (`Matching.ranked`): one search for the episode, confirmed by the episode's own page, since a
  search does not say of which show each result is; then the newest 50 of the show's list,
  for one too new to be searched. Never the whole list: requests count towards a quota.
- **A show needs more than its name**, which others have too: one of the feed's 10 newest
  episodes has to be among the newest 50 there. A show that sync brought has none before its
  feed is read, so it waits for that (`SyncCoordinator.onShowsRead`). The Spotify import notes
  the shows it follows as known, since the owner follows them there.
- **Failures** wait 5 minutes, then twice as long up to an hour, and never less than Spotify
  says. Being offline is not shown. An ended sign-in stops everything until the owner signs in,
  and what was saved meanwhile then goes.
- **Its sign-in is apart from the import's** (`SpotifyAccess`): the scope `user-library-modify`
  alone, kept in the Keychain. A refresh token works once, so renewals are shared and the
  next token is kept before anything else is asked.
- **Nothing is removed on Spotify**: there is no request for it in the client.

### The app's screens (`Sonic/`)

- **`AppModel`** (`@MainActor @Observable`, in the environment) owns the
  container, `Library` and `Refresher`, the window's place (`selection` in
  the sidebar, `path` of pushed `Route`s, which a new selection clears),
  Home's open groups (kept here so they outlive Home), and the sheets and
  alerts. Work a person starts (follow, import, unfollow) runs in its methods,
  not in a view's task, so closing a sheet does not cancel it. Menu commands
  (`SonicCommands`) and screens call the same methods.
- **Screens read with `@Query`** built from `Queries.swift`'s descriptors in
  their `init` (`ShowView(showID:)`, `EpisodeView(showID:guid:)`), and get
  every save without reloading. Home's window starts on the hour
  (`HomeView.windowStart`), so the query stays the same while the window is
  redrawn within the hour.
- **An episode has one menu** (`EpisodeMenu`), in every list and on its page, where it leaves
  out what the page has buttons for (`isOnPage`). A new action goes there, not onto the page.
- **A failed check is kept on its show** (`Show.refreshError`, written to be shown), and
  Settings lists the shows that have one (`Show.withFailedCheck()`, `FailedChecksSheet`). There
  is no count beside it: the row and the list follow the library, whoever checked the show.
- **Settings has a tab for each subject** (`SettingsTab`, `SettingsPage`), and the
  window takes the height of the one that is open. A new setting goes into its
  subject's section; `SettingsTests` fails when a tab outgrows a small screen. What
  opens Settings for one subject (Home's sync notice) sets `AppModel.settingsTab` first.
- **Home's rows carry their own ids** (`HomeRow.id`: `continue|…`,
  `group|…`, `episode|…`, `all|…`). `List` tells rows apart by id across
  sections, and an episode in progress is often new from its show too: with
  the episode's identity in both places, the list drew one row's content in
  the other's (`HomeRowsTests`).
- **Artwork** goes through `ArtworkLoader` (an actor): a URL cache on disk in
  the container's Caches, ImageIO thumbnails at the drawn pixel size, an
  `NSCache` of decoded thumbnails and one download per picture at a time. The
  show's initials stand in until it loads. How large it is drawn comes from
  `ArtworkSize`, by the kind of place, so that lists stay alike.
- **The test host stays out of the owner's library.** When
  `XCTestConfigurationFilePath` is set, `AppModel.live()` opens an in-memory
  library and `start()` checks nothing.
- **Single window:** `CommandGroup(replacing: .newItem)` turns ⌘N into
  Follow a Show, so the `WindowGroup` never opens a second library window.
- **Search** (`Search/`) is a `.searchable` field in the toolbar; while it
  holds anything, `SearchView` replaces the detail pane's root, and picking a
  sidebar place clears it. A search that begins or ends closes the pages pushed before
  (`SearchModel.onActiveChange`, at once), so `AppModel.open(_:leavingSearch:)` ends the
  search first and then pushes its page. Words also look through the library, at once:
  `LibrarySearch` (SonicLibrary, an actor, `Library.search`) keeps titles and
  transcripts folded and reads them again only when `LibraryStore`'s
  `catalogueChanges` or `transcriptChanges` has rung since, which playback's saves
  never do. It answers with keys (`LibraryFound`), and `LibraryResults` looks the rows
  up as every list does, so they stay live; `SearchView` asks again after a save.
  `SearchModel` (owned by `AppModel`) waits 350 ms for the directory
  after the last keystroke, cancels the search before, and drops an answer
  that arrives after a newer search started (a generation count), so the
  list always matches the field; the last answer stays up while the next
  loads. The sidebar has a field of its own (`AppModel.librarySearch`, `Sidebar`),
  which narrows its playlists and shows by `SearchTerms` and leaves the page and the
  selection alone; `findNewShows` hands its words to the toolbar's search.
  What it lists is sorted by `SidebarOrder` (in `AppModel`): the order chosen, kept on this
  Mac, and when everything was last heard (`Library.lastHeard`, off the main thread). It asks
  again when `LibraryStore.heardChanges` rings, which is after a stretch of listening or a
  change to a playlist's episodes, and never for a saved place; a `@Query` over the history
  would run after every save. When the shows were last updated (`Library.lastUpdated`: one
  episode of each, about 60 ms for 120 shows of 400) is read the same way, by `episodeChanges`.
  Until what the chosen order goes by is there the sidebar lists no playlists and shows.
  Following from search (`AppModel.followFound`) stays on the results:
  the button turns to Following. Whether a result is followed is decided by
  `FollowedShows`: the library's feed addresses, plus the ids of shows
  followed from search, whose feed may have moved since. A result opens
  `ShowPreviewView` (`Route.preview`), which reads the feed with
  `Library.preview` and stores nothing until Follow. The test host gets
  `SearchModel.offline()`, which never touches the network.

- **Playback on screen**: `AppModel` owns the `Player` and `NowPlaying` and
  forwards the actions lists offer (play or pause, Play Next, Play Last,
  mark played; each library change runs in a task and an error becomes an
  alert). `PlayerBar` floats over the end of the detail pane; `MiniPlayer` (the
  `MenuBarExtra`, `.window` style) shares its controls (`PlayerControls`).
  The `Scrubber` keeps a dragged value and seeks once on release. Episode
  rows get a `PlayButton` and the `EpisodeMenu` context menu
  (`EpisodeListRow`); the episode page lists cached chapters
  (`@Query(ChapterSet.withKey)`, fetched on opening with `ensureChapters`)
  and plays timestamps through an `OpenURLAction` that catches
  `sonic-timestamp:` links.
- **Liquid Glass** is for what floats over the content, never for the content: the system's
  toolbar, sidebar, sheets and menus, and Sonic's own player bar and Back to Now. A bar at the
  edge of a page (History, search, the transcript, the Spotify import) is a `safeAreaBar` with
  neither background nor line: the system fades what scrolls under it.
- **The player bar is one for all pages**, so that its picture and its speakers list stay when
  the page changes. It is an overlay of the split view, since a page that opens covers whatever
  belongs to the `NavigationStack`. `PageFrame`, around every page, tells it where the pane is
  (the sidebar can be dragged and closed) and keeps room for it at the page's end. Below about
  750 points it has two rows (`ViewThatFits`). `PlayerBarTests` holds the room, the pushed page
  and the rows.
- **What a resize changes is read by small views only.** The pane's place and the bar's height are
  in `WindowLayout`, which `RootView` makes and does not read: `FloatingPlayerBar` and
  `PlayerBarRoom` do. Read in `RootView`, they had the window, the sidebar and the page drawn anew
  for every step. `BodyRuns` counts the bodies in a Debug build, and `PlayerBarTests` holds
  that a resize runs none of them.
- **Lists that name episodes by key** (Up Next, Downloads, Saved, playlists)
  look them all up at once: `WithEpisodes` holds one `EpisodeLookup` (six
  queries, whatever the list's length) and hands each `KeyedEpisodeRow` an
  `EpisodeSummary` from its `EpisodeIndex`. Not a query per row: SwiftData runs
  every live query again after every save, and playback saves every 15 seconds.
  The queries match on the episode key alone (a set lookup), and the index
  files rows by the whole key, since two shows can use the same one. A row is
  one container whatever it holds, so `List` builds only those on screen. Rows,
  menus (`EpisodeMenu`) and the episode page all take an `EpisodeSummary`, so
  an episode of a show not followed looks like any other, minus the show notes
  and with an offer to follow.
- **Titles and show names are links** (`Components/PageLinks.swift`), in `EpisodeRow` and so in
  every list, in the player bar and over an episode's bookmarks. `QuietLinkStyle` underlines them
  under the pointer. It is a button in most places, also in rows that are links themselves, where
  it has to keep the click to itself; where `clicksSelectRows` is set it is a tap, which the list
  hears too, so that a row can still be selected and dragged by its title (`PageLinkTests` clicks
  on them in every list). `EpisodeSummary.showRoute` says where a name leads.
- **The transcript** (`TranscriptView`) hears the player through a view of its own
  (`CurrentParagraph`), so the page is drawn again when the paragraph changes and not
  twice a second. Scrolling by hand (`onScrollPhaseChange`) stops it from following.
- **Playlists on screen** (`Playlists/`, `AppModel+Playlists.swift`): the
  sidebar's `PlaylistsSection`, `PlaylistView` (its name, Save All and Play All are
  the section header, so they stay put; the context menu and double click come from
  `contextMenu(forSelectionType:)`; a click selects, here and in Up Next, which set
  `clicksSelectRows`), `PlaylistNameSheet` for both creating and
  renaming (`PlaylistNameRequest`), and `AddToPlaylistMenu`. A playlist that
  was just made empty, or the only one an import added, opens.
- **One file picker** (`AppModel.chooseFile(for:)`, `FileImport`) serves OPML
  and playlist files; what was asked for decides the types it offers and who
  reads the file. What Sonic writes is a `TextFile` (bookmarks as Markdown, shows as
  OPML); the window's save panel for the shows is `SubscriptionExporter`.
- **One library window** (a `Window` scene, so "Open Sonic" in the menu bar
  brings it back rather than opening a second). The `MenuBarExtra` is bound to
  `MenuBarSetting`, which ignores writes that change nothing: SwiftUI writes the
  value back on every pass, and announcing each one redrew the scenes for ever.
  The test host has the menu-bar item too, so such a loop fails the tests.
- **Keys**: the Controls menu holds the player's shortcuts; Space is a local
  `NSEvent` monitor in `AppDelegate` that passes the key on while a text
  field (an `NSText` field editor) is first responder, since a plain-space
  menu shortcut would take spaces from the search field. The Spotify import's
  window keeps its Space too: there it ticks the selected show.
- **Quitting** (`AppDelegate.applicationShouldTerminate`) answers
  `.terminateLater` while an episode is in the player or Drive is connected,
  hides the app, waits for `AppModel.prepareToQuit` to save the place and send
  it, then lets the app go.

Commands, from `apps/apple/`: `swift format lint --strict --recursive
SonicKit/Package.swift SonicKit/Sources SonicKit/Tests Sonic SonicTests`
(`swift format format --in-place …` to fix); `cd SonicKit && swift test
-Xswiftc -warnings-as-errors`; `xcodebuild test -project Sonic.xcodeproj
-scheme Sonic -destination 'platform=macOS'`. The project sets warnings as
errors for Swift and C. `scripts/mac.sh` wraps these (`check`, `build`, `run`,
`install`).

## Scripts (`scripts/`)

Bash, kept to the bash 3.2 that macOS ships (no associative arrays, empty
arrays expanded with `${a[@]+"${a[@]}"}`), checked with shellcheck. Each has
`--help` (printed from its header comment), `--dry-run` (every command goes
through `run`, which prints instead) and `doctor`.

- `android.sh`: finds JDK 21 (`JAVA_HOME` if it is 21, else
  `/usr/libexec/java_home -v 21`, else the usual folders), the SDK
  (`ANDROID_HOME`, `local.properties`, Android Studio's folder) and adb; checks
  the signing key before building; needs exactly one authorised phone (or
  `--serial`), with hints for none, unauthorised and offline; installs with
  `--user 0`; never uninstalls. `key` creates the key with the password passed
  to keytool through the environment and writes `keystore.properties` with
  mode 600; `SONIC_KEYSTORE_PROPERTIES` points it elsewhere, for trying it.
- `mac.sh`: checks Xcode 27; builds into `apps/apple/build/DerivedData.noindex` (a
  name Spotlight skips, so builds are not offered beside the installed app);
  `install` replaces only an app whose bundle id is Sonic's, asks a running
  Sonic to quit first, copies to a temporary name before swapping it in, then
  gives the app a new date and registers it, or the Dock would keep the old icon.
  `sign` reads the team's id from the Apple Development certificate in the Keychain and
  writes `Signing.local.xcconfig`.

## CI (`.github/workflows/`)

| Workflow | Runs when | Does |
| --- | --- | --- |
| `contract.yml` | `schema/`, `fixtures/` or `tools/` change | ruff format and lint, pytest (every fixture and feed case), CLI validation of the valid fixtures |
| `android.yml` | `apps/android/`, `schema/`, `fixtures/` or `scripts/android.sh` change | `scripts/android.sh --dry-run check` (its JDK and SDK lookups on Linux), spotlessCheck, test, lint, debug and unsigned release builds |
| `apple.yml` | `apps/apple/`, `schema/`, `fixtures/` or `scripts/mac.sh` change | On the `xcode-27` image (macOS 27, arm64): `scripts/mac.sh doctor` and a dry-run install, swift-format lint, SonicKit tests with warnings as errors, the app's tests, a Release build |
| `scripts.yml` | `scripts/` change | shellcheck, `bash -n` and `--help` for both scripts |

## Planning document

- `docs/plan.html` is the plan and its only copy: one self-contained page
  (inline CSS, inline SVG diagrams, no script). There is no Markdown version.
- The same file is published, unchanged, as a Claude artifact so the owner can
  comment on it: <https://claude.ai/artifact/CktVSVHNHv1xJ8p4ET1DJX> (slug
  `5f353d4a-64b5-457f-89df-21bb1d69fba8`, private to the owner). The artifact
  serves the file as `index.html`.
- To change the plan: edit `docs/plan.html`, republish that file to the same
  artifact (in Claude Code, the artifact server's publish-from-files tool with
  the slug above and the live version as base), and commit the file in the same
  piece of work. Git and the artifact then never differ.
- Comments live on the artifact, not in git. A session reads them with the
  artifact comment tools. A change agreed in a comment is made in the file and
  republished.
- Page conventions: each chapter is a `<section>` whose `id` is its anchor in
  the contents list; requirement and decision rows carry ids such as `r1`
  and `d1`, and the numbers of withdrawn rows are not reused; colours and
  fonts are tokens in the `:root` block, and the light and dark palettes are
  kept in step; diagrams are hand-written inline SVG styled by the `dg-*`
  classes.
- The app mockups in the "Screens and design" chapter are HTML and CSS, not
  images: `mk-*` classes, coloured by the `--app-*` tokens (kept in step across
  the light and dark palettes, so the mockups follow the page theme), with
  icons referenced from the SVG sprite at the top of `<body>`. Inside a mockup
  only `div` and `span` are used and sizes are in px, so the prose rules do not
  reach in and the picture does not scale with the reader's text size. A
  settled decision uses `.pill[data-state="decided"]`; an answered fact, and a
  finished roadmap item, use `.checklist li.done`.
- Colour themes in the same chapter are `th-<name>-l` and `th-<name>-d`
  classes that re-point the `--app-*` tokens, so one mockup can be shown in any
  palette and mode. Detail variants are small modifier classes on a `.mk-crop`
  (for example `.mk-sq`, `.mk-rd`, `.mk-serif`, `.mk-glow`).

## Update rule

When a component is built or changes shape, update its section here: key
files, data flow, and the commands needed to build, test and debug it.
