# Architecture

This file describes what is built. The intended design, including what is not
built yet, lives in the "Architecture" chapter of [docs/plan.html](docs/plan.html).

## The big picture

- Two native apps with no shared code: `apps/android` (Kotlin/Compose, started)
  and `apps/apple` (Swift/SwiftUI, not started). No backend: each app fetches
  feeds and audio itself and keeps its data in its own database.
- One store between devices: a private `Sonic` folder in the owner's Google
  Drive holding five kinds of JSON file (`subscriptions.json`, `saved.json`,
  `progress.json`, `history-<year>.json`, `playlists.json`). There is no
  GitHub sync; it was planned at first and withdrawn on 2026-12-18.
- The apps meet only at the **contract** in `schema/`: the file formats, the
  rules for reading, writing and merging, and fixtures that both apps' test
  suites run. `tools/` holds a Python reference implementation of the same
  rules, tested against every fixture, so the fixtures themselves are checked.

```
             schema/ (JSON Schemas, README rules, fixtures)
            /                    |                       \
  tools/ (Python reference)  apps/android tests      apps/apple tests (later)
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

## The feed corpus (`fixtures/feeds/`)

The second contract between the apps: what reading a feed produces.
`fixtures/feeds/README.md` states the rules; `cases/` holds 27 synthetic feeds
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
| `feeds/` | The reference feed reader: `values` (the date, duration, number, flag and URL grammars), `reader` (bytes to the normalised feed), `live` (the live check), `cli` (`feeds read`, `feeds live`) |
| `spotify_import/` | `auth` (PKCE, loopback), `spotify` (paged API client), `directory` (iTunes Search, throttled), `feeds` (fetching, then the reference reader, so matched episodes get the apps' keys), `matching` (pure matching rules), `run` (orchestration), `output` (OPML, playlist file, report) |
| `cli.py` | Argument parsing and logging setup; subcommands may live in their own module and register themselves (`spotify_import/cli.py`) |

Conventions: network access is passed in (an `httpx.Client`, a fetch
function, a sleep or clock function), so tests run offline with `respx` and
fake clocks. Logs go to stderr through `logging` (`-v` info, `-vv` debug);
results go to stdout. Every file the tools write for the apps is validated
against the contract before it is written.

Commands, from `tools/`: `uv run pytest`, `uv run ruff check .`,
`uv run ruff format .`.

## Android app (`apps/android/`)

Gradle 9.9.4 (wrapper checksum-pinned), AGP 9.5.3 with **built-in Kotlin**
(no `kotlin-android` plugin; AGP compiles Kotlin itself), Kotlin 2.5.0,
Compose BOM 2026.12.00, versions in `gradle/libs.versions.toml`.

| Module | Role |
| --- | --- |
| `:app` | The application: `SonicApplication` (logging), `MainActivity` (single activity, Compose), `ui/theme` (Material You, with the plan's Tide palette as fallback), `ui/home`, `logging` |
| `:core:model` | Pure Kotlin (JVM): domain rules that need no Android, starting with `PodcastId` |

- **SDK levels:** minSdk 36 (Android 16, the owner's phone, decision D7),
  compileSdk 37.2 (the Compose libraries require 37.1 or later), targetSdk 37.
- **Contract tests:** JVM test tasks get the system property `sonic.repoRoot`
  (the repository root) and read fixtures from `schema/fixtures` directly;
  `PodcastIdTest` runs the shared id vectors. The sync code in phase 1 adds
  the files, canonical and merge fixtures the same way.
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

Commands, from `apps/android/`: `./gradlew spotlessCheck test lint
assembleDebug assembleRelease`; `./gradlew spotlessApply` to format. In AGP 9
`test` runs the debug unit tests only.

## CI (`.github/workflows/`)

| Workflow | Runs when | Does |
| --- | --- | --- |
| `contract.yml` | `schema/`, `fixtures/` or `tools/` change | ruff format and lint, pytest (every fixture and feed case), CLI validation of the valid fixtures |
| `android.yml` | `apps/android/` or `schema/` change | spotlessCheck, test, lint, debug and unsigned release builds |

The Mac workflow (Swift package tests on a macOS runner) arrives with
`apps/apple`.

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
