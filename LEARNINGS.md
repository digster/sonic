# Learnings

Things that cost time once. Read before working in the area.

## The Drive file contract

- **Python reads big integers exactly; Kotlin and Swift do not.** JSON numbers
  become doubles on both apps, so `9007199254740993` is read as `…992` there
  but exactly in Python. The contract therefore treats every number as a
  double (RFC 8785): a value no double holds exactly makes a file invalid, and
  integer literals are written as ECMAScript writes the double (`10^21` is
  `1e+21`). Python's `json` would otherwise make the reference implementation
  disagree with both apps.
- **String order is UTF-8 byte order.** Kotlin's `String.compareTo` compares
  UTF-16 units (an emoji sorts before U+FF61), and Swift's `String <` uses
  canonical equivalence (`é` equals `e` + U+0301). Compare UTF-8 bytes, or code
  points, for both sorting and merge tie-breaks.
- **Library JSON writers are not canonical.** Swift's `JSONEncoder` escapes
  `/`; kotlinx serialization keeps a number's source text in `JsonPrimitive`.
  Use a small hand-written writer and test it on `schema/fixtures/canonical`.
- **Write expected merge results by hand, from the rules.** Two fixtures
  first failed because a device that followed one show, which the other device
  then removed, correctly trips the empty-library guard. The fixture was wrong,
  not the code, and generating expectations from the code would have hidden it.

## Feed reading

- **`\d` means different things on each platform.** Python's `re` matches any
  Unicode digit (`١٢` reads as 12), Kotlin's `Regex` only 0-9, Swift's regex
  engines both. Every shared grammar is ASCII-only: `re.ASCII` in Python,
  `[0-9]` spelled out elsewhere. A test caught this in the reference reader.
- **Real feeds hide the channel's real title and link.** 30 of 37 surveyed
  feeds have an `<image><title>` and 16 put `atom:link` before `<link>`: read
  only direct children of `channel`, matched by namespace URI.
- **Pull parsers lose text.** Android's `XmlPullParser.nextText()` throws on a
  child element, and SAX-style parsers hand text over in pieces. A title's
  text is all character data inside the element, concatenated.
- **Use the reference reader in tools too.** The Spotify import had its own
  small reader; it now goes through `sonic_tools.feeds.reader`, so the keys it
  writes are the keys the apps will compute.

- **Descriptions use empty paragraphs as spacing.** Of 12 well-known feeds
  (December 2026), 7 had `<p><br></p>`, `<p>&nbsp;</p>` or `<br><br>` in most
  episodes, and 5 used bold one-line paragraphs for headings; one used real ones. Read
  notes into blocks and leave the space to the page.

- **Real transcripts are not what the specification shows** (December 2026, 13 files of
  7 feeds): JSON word by word, or as a bare list with other names; speakers as prefixes in
  VTT; SRT sent as `text/plain`. Look at the shape of real files (letters masked, so no
  text is copied) before writing the rules.
- **Feeds still give plain `http://` audio** (three of the 37 surveyed shows: all 685 episodes
  of Americast, 204 of The Talk Show, 8 of Hardcore History), which Android and macOS refuse.
  It only showed once playback errors did. Fetch with `SecureAddress`, and at every redirect:
  the BBC's hosts answer over https and still redirect to plain addresses.
- **Ask a host the way the app does before saying what it cannot do.** `curl` under its own
  name got a 403 from the BBC's audio host over https, and that was written down as "no
  https". With Sonic's user agent the same address answers, for old and new episodes alike.
- **A debug build made outside this folder is signed with another key**: `keystore.properties`
  is git-ignored, so a second worktree falls back to Android's debug key, and an update test
  between the two fails with `INSTALL_FAILED_UPDATE_INCOMPATIBLE`. Build both versions in the
  same worktree.
- **A copy of the Mac app with its own bundle id also fills the real Spotlight.** Empty its
  library and let it run once more before deleting it, so that it takes its items out.
- **A `CSSearchQuery` needs an attribute by name** (`title == "*word*"cd`); the `** ==` form of
  `mdfind` finds nothing and reports no error. Items need no signing identity: an ad-hoc
  signed, sandboxed app is indexed.
- **SwiftUI on the Mac: `.buttonStyle(.link)` and `Link` ignore `.tint`** and stay the system's
  blue. `ThemedLinkStyle` takes the theme's. `.borderedProminent` does follow the tint, and
  picks a dark label by itself on a light one.
- **`performScrollTo` scrolls only the nearest scrolling parent.** For something in a sideways
  row on a page that scrolls down, scroll to a neighbour in the page first.
- **Podrolls give addresses and no names** (85 shows in 2 of 37 feeds, December 2026), and
  the specification's guids can only be looked up with a key. The top of a feed names its
  show: cut it before the first `<item` and close what is open, and the strict reader takes it.
- **A new field of the feed stays empty for a feed that does not change**: conditional
  requests get "not modified", and nothing is read. Clear the validators once.
- **"(Video)" in a title is not a video in the feed.** Creative Codex has such episodes, and the
  owner has watched them elsewhere, but Spotify hosts the show: it keeps the picture to itself and
  gives every other app an MP3 (`audio/mpeg`, checked in the file too). None of its 101 episodes has
  a video enclosure or a `podcast:alternateEnclosure`. The same videos are on the show's own YouTube
  channel, under other titles. Look at the enclosure before building anything on a title.

## Porting the contracts to Kotlin

- **Write the port before trusting the reference.** Porting exposed seven
  places where the Python reference accepted what another platform would not
  (or the reverse): `1E400` read as infinity, lone surrogate escapes,
  Python's `$` matching before a trailing newline, impossible dates passing a
  pattern, year 1 at +01:00 crashing a merge, lowercase-only URL schemes, and
  XML decoding left to the parser. Each became a contract rule and a fixture.
- **Android's `KXmlParser` is lenient.** It accepts `&#1;`, duplicate
  attributes, junk after the root element and a cut-off document, keeps raw
  tabs in attribute values, and replaces bad bytes with U+FFFD. Robolectric
  runs the real parser (`com.android.org.kxml2.io.KXmlParser`), so a probe
  test shows exactly what it does; `FeedXml` enforces the rest.
- **Decode feed bytes yourself.** expat cannot read Shift_JIS and KXmlParser
  hides encoding errors, so both readers decode (byte-order mark, declared
  encoding, UTF-8) before parsing, and hand the parser text.
- **JSON Schema "integer" is any whole number**: `1.0` and `1e2` qualify.
  `maxLength` counts code points, not Kotlin's UTF-16 `length`.
- **Use `matchEntire` in Kotlin** for whole-string patterns; Java's `$` also
  matches before any final line terminator.
- **Platform `Double.toString` is not ECMAScript's.** `:core:sync` finds the
  shortest round-trip digits with `BigDecimal` instead; a test checks 20,000
  random doubles round-trip.

## Android UI and tests

- With Kotlin warnings as errors, `-> Unit` branches in a `when` statement fail
  the build ("expression is unused"); use an empty block with a comment.
- In a composable, take the language from `LocalLocale.current.platformLocale`; lint
  refuses `Locale.getDefault()`. A test changes it with
  `view.dispatchConfigurationChanged(…)`: providing another `LocalConfiguration` does
  not reach `LocalLocale`, which reads the Compose view.
- Lazy lists only compose what is on screen: in a Robolectric test, scroll with
  `performScrollToNode` before asserting a row further down.
- To look at a screen without a device, render it in a throwaway Robolectric
  test with `@GraphicsMode(NATIVE)` and `onRoot().captureToImage()`. Dialogs
  are separate windows and need `onAllNodes(isRoot())`. Delete the test and
  images afterwards.
- KSP 2.3.16 with Room 2.8.5 works with AGP 9's built-in Kotlin.
- Robolectric's default screen is small (about 320 x 470 dp). Tests failed
  because the player's controls were pushed off screen, which was a real bug
  for split screen: give large artwork `weight(1f)` and let it shrink, and
  make long dialogs scroll.
- Material 3 1.5 deprecates the value-based `Slider`; use `rememberSliderState`
  with the `Slider(state, onValueChange, onValueChangeFinished)` overload. Its
  `rememberSliderState` takes the range positionally. To read a library's
  real signatures, unzip `classes.jar` from the AAR in the Gradle cache and run
  `javap`.
- `RangeSlider` too: `rememberRangeSliderState` with `RangeSlider(state, onValueChange)`. Its
  start can never be set past its end, so when both move, move the start out of the way first.
- A partial `ColorScheme` lets Material's purple defaults show in sliders and
  tracks: give the fallback palette its secondary and surface-container tones.
- Media3 marks media button preferences, `pauseAtEndOfMediaItems` and the
  session callback's media-item overrides "unstable": opt in with
  `@OptIn(UnstableApi::class)` where used (lint fails otherwise).
- Lint wants `<plurals>` for "%d minutes"; use `pluralStringResource`. It also
  flags "%1$d new" (any word after a number): plural it, or reword so a
  number is followed by punctuation ("Imported: %1$d.").
- Reading strings with `LocalContext.current.getString` in a composable fails
  lint (`LocalContextGetResourceValueCall`); use `LocalResources.current`.
- material3 1.5 deprecates `ListItem(headlineContent = …)`; with warnings as
  errors, write a plain clickable `Text` row or use the content-lambda overload.
- Robolectric's default screen is small (about 320 × 470 dp): a row below the
  fold "exists but is not displayed". Give such tests
  `qualifiers = "w411dp-h891dp"`.
- `hasAnyAncestor(hasAnyDescendant(hasText(x)))` matches every node in the
  list (the list is everyone's ancestor). Pick rows by index or by a unique
  merged node instead.
- JVM test names cannot contain `;` (nor `.`, `:`, `/`, `<`, `>`, `[`, `]`).
- Robolectric builds a new `Application` for every test and closes the
  previous one's database. Work started in `Application.onCreate` must not
  throw into the test (the app scope has a `CoroutineExceptionHandler`) and
  must not need WorkManager (look it up lazily: it is not initialised there).
- `:app` tests that build a `SonicDatabase` need `room-runtime` on their own
  classpath: `:core:data` keeps Room as an `implementation` dependency.
- A repository that stamps imports with "now" needs a test clock set to a
  real date: a clock at 1970 makes every 2026 file look newer.
- A `PendingIntent` per show needs something `Intent.filterEquals` sees:
  extras do not count. `Intent.setIdentifier("show:<id>")` keeps one per show.
- A local function inside a composable and an interface method of the same
  name: `override fun x() = x()` calls itself. Name the local one differently.
- Robolectric reads notifications back with
  `shadowOf(notificationManager).allNotifications`; grant
  `POST_NOTIFICATIONS` with `shadowOf(app).grantPermissions(...)` first, or
  nothing is posted.
- `runBlocking` on the test thread deadlocks a `viewModelScope` flow under
  Robolectric (both want the main thread). Set `Dispatchers.setMain(UnconfinedTestDispatcher())`
  for the test, or render the view model through Compose.
- material3 1.5 deprecates `rememberModalBottomSheetState(skipPartiallyExpanded = true)`;
  use `rememberBottomSheetState(SheetValue.Hidden, setOf(SheetValue.Hidden, SheetValue.Expanded))`.
  Make sheet content scroll: a short screen cannot fit seven actions.
- Lint wants a composable's `modifier` as its first optional parameter; add new
  optional parameters after it.
- Robolectric 4.18 deprecates `addResolveInfoForIntent`; register a stand-in
  activity with `addActivityIfNotPresent` and `addIntentFilterForActivity`.
- Lint's `UseKtx` flags `Uri.parse`; use `String.toUri()` from core-ktx.
- A new Room version's schema JSON is written while the build compiles, after
  the test assets were gathered: the first migration test run after bumping
  the version fails to find it. Run again (and commit the schema).
- Media3 1.11 reports chapters from MP3 (ID3 CHAP) and M4A (QuickTime) alike
  as `androidx.media3.extractor.metadata.Chapter` entries in the tracks'
  format metadata; use that interface rather than `ChapterFrame`.
- **Media3's Cast player never ends and never fails.** `RemoteCastPlayer` (1.11) maps a finished
  episode and an unplayable one to `STATE_IDLE`, `getPlayerError()` is always null, its speeds
  end at 2, and its timeline is empty until the speaker has loaded. Whatever hangs on "ended"
  (Up Next, the played mark, sleeping at the end) stops without a word. The Cast SDK does say
  why it is idle (`MediaStatus.getIdleReason`): hence `SpeakerPlayer`.
- **A player without `COMMAND_CHANGE_MEDIA_ITEMS` throws on `clearMediaItems()`**, and
  `SimpleBasePlayer` throws for each command it offers without a handler. In a coroutine that
  just stops the work: the handover to a speaker went missing that way, without a crash.
- **Commands to a speaker answer into each other**: after a jump its status still says "paused"
  while the play that follows is on its way. Note what is wanted before sending the first.
- **An emulator with Google Play finds the real speakers of the house** it runs in. Connecting ends
  what plays there: ask the owner first, and ask the speaker what it is doing
  (docs/casting-from-the-mac.md has how). Muted, it can be tested at any hour.
- **A speaker can be missing from the list though Android knows it.** Google Play services lists it
  for an app only once the speaker has said that it can play for it, and seems to remember a
  "no", or none, for a while: with Spotify on one speaker, it and the group it leads were gone for
  ten minutes, and back at once after Play services was restarted. `dumpsys media_router` shows
  all of them; `MediaRouter2.getRoutes()` only those that count.
- **Every device on a speaker hears the same status**, so a phone went on following the Mac's
  episode as its own. The status names nobody: put a note in the media's `customData`, which
  comes back to all of them. To take over without a break, `QUEUE_INSERT` an entry with the new name
  *before* the current one; `QUEUE_UPDATE` with a new note is accepted and does nothing.
- **A fake written from what one has read agrees with what one has read.** Thirty tests passed for a
  way of taking over that no real speaker follows. Try the one step that was only read about on the
  real thing first, then make the fake do as it does, see the tests fail, and fix the code.
- **`endCurrentSession(false)` stops the speaker all the same** when the Cast options say
  `setStopReceiverApplicationWhenEndingSession(true)`. Leave that off, and stop what is yours yourself.
- **Media session numbers start from 1 again with every run of the receiver app.** "Session 1" of
  a new run is another episode: compare the app's `sessionId` too.
- **One `Task` for each command loses their order.** A pause could overtake the jump before it.
  Send at once, and only wait for the answer in a task.
- **A clock that goes on during sleep adds the night to an episode's place.** Guess on from the last
  word only for as long as a speaker may be silent.
- **A fake that is kinder than the real thing hides faults.** The fake speaker told its place with
  every change; a real one is silent while it plays, so its last word can be an hour old.
- `SimpleBasePlayer` caches its state: a test stub that changes position by
  hand must call `invalidateState()`.
- `SliderState` in material3 1.5 has no public value range; with the
  default 0..1, `value` is already the fraction.
- A view model in a Navigation 3 entry is cleared when its tab is left, and
  `viewModelScope` with it. Work the listener started and expects to finish
  (imports, following a show, creating a playlist) runs in `AppContainer.scope`,
  passed in as the view model's `work`; `viewModelScope` is for observing.
  `LibraryImportTest` shows the failure: an OPML import followed 0 of 2 shows
  after the screen went.
- Spotless turns `null -> Unit` into `null -> { Unit }`, which still fails
  "expression is unused". Write the branch as a block with a comment.
- A `LazyColumn`'s content lambda is not composable: read
  `MaterialTheme.colorScheme` (for a row tint, say) before the `LazyColumn`
  and pass the value in.
- A tab's own state goes with it: Navigation 3 drops a popped entry's
  `rememberSaveable` state and view model, and switching tabs clears the back
  stack. State that should outlive a tab (Home's open show groups) lives in
  `SonicShell`. A `Set` cannot go in a Bundle: save it through a `Saver` as a list.
- material-icons-core holds only about 50 filled icons. List them before
  reaching for one: `unzip -l` on the `material-icons-core-release-api.jar` in
  the Gradle cache (`KeyboardArrowDown` is there, `ExpandMore` is not).
- `SyncCoordinator.disconnect()` forgets the folder, then Google's token: a
  test that waits for the first must also wait for the second.
- To test a download cut off midway, MockWebServer 5 has
  `onResponseBody(SocketEffect.ShutdownConnection)`: it sends part of the body
  and drops the connection.

- **`advanceUntilIdle` leaves `backgroundScope` alone**: work launched there
  (an app-scope stand-in) does not run, so a test that waits on it must launch
  it in the test's own scope.
- **A `TextButton` keeps its minimum width** even with no content padding, so
  a short label ("More") sits indented from the text above it; a clickable,
  link-coloured `Text` lines up.
- **Lint fails on an unused string** (`UnusedResources`, warnings as errors):
  a spinner's TalkBack label is a good use for a "Loading…" string.

- **A `Scaffold` pads for the status bar but does not consume it.** Its content
  padding includes the system bars when it has no top bar, and a screen inside with
  a top bar of its own leaves room for them again: a status bar's height lost at the
  top of every screen since the first build, taken for the large title's. Follow `Modifier.padding(padding)`
  with `.consumeWindowInsets(padding)`; `.imePadding()` after it then adds only what
  the keyboard covers beyond the bars.
- **Nested scroll reaches the innermost connection first.** `onPostScroll` (what the
  list did not use) goes from the list outwards, so a connection placed inside a
  `PullToRefreshBox` takes a pull before refreshing does. React to
  `NestedScrollSource.UserInput` alone, or a fling into the top counts as a pull.
- **A lazy list holds on to its first visible item's key**, so rows that come back
  above it (a search cleared) leave the list scrolled past them. Give the narrowed
  list a `LazyListState` of its own.
- **`shadowOf(Looper).idle()` does not move Robolectric's clock**, and ExoPlayer's own
  thread waits on it: the player reads the file's length and then buffers for ever.
  `idleFor(Duration.ofMillis(10))` in the waiting loop plays a real WAV file to its
  end, faster than real time (`PlaybackServiceShowTest`).
- **Robolectric's audio track says that all it was given has been heard.** ExoPlayer asks it where
  the episode is only until it knows that it has handed over the last of the audio, and counts by the
  clock from there; so tests mostly pass. When the thread that reads the file is held up just before
  that word, the player is at the end of the episode at once: a test on CI heard `[2000, 10000]`.
  `SteadyAudioTrack` never says that, for tests that care where the player is. (A track that
  plays by the clock itself is no way out: Media3 also asks `System.nanoTime()`, which Robolectric
  leaves to the real machine.)
- **A test that fails with "uncaught exceptions before the test started" is not the one at fault**
  (`UncaughtExceptionsBeforeTest`): work of an earlier test went on after it. The suppressed exception says
  whose. `cancel()` does not wait, so a query still under way meets the closed database: end a scope with
  `cancelAndWait` (`TestScopes.kt`) before `db.close()`. Room's reads run on threads called
  `arch_disk_io`, not on the coroutines' own; a shadow of `SQLiteSession` can hold them up.
- **Do not let a test's clock run ahead of ExoPlayer's thread.** On a busy machine the player then looks
  too late, and finds itself behind the end of what it was to skip. `shadowOf(exoPlayer.playbackLooper).idle()`
  after each step waits until it has done what is due.
- **To see a race every time, hold up one side of it.** A shadow whose `close()` sleeps for 40 ms failed the
  test on every run, where under load it failed now and then; slower writes did nothing, which
  showed that the race was elsewhere.
- **ExoPlayer's `createMessage(…).setPosition(…)`** is delivered when playback gets
  to a position by playing, never by a seek over it: what an outro skip needs.

- **A text field in a dialog can hang a Compose test under Robolectric**: the test
  waits a minute, then says "Compose did not get idle". The test library asks for the
  layout again itself (`RobolectricIdlingStrategy.requestLayoutIfNeeded`), without end;
  a phone does not. Do not raise the time limit: have the screen hand out what its
  dialog is for, and test that. (`PlaylistScreenTest` types into a one-line field in a
  dialog and passes; a field of several lines did not.)
- **The same goes for a field beside a line of text, or in a dialog that scrolls**: a
  minute's wait, then out of memory, which fails the tests after it as well ("Array index
  out of bounds"). Give the screen its dialog as a parameter and test with a stand-in
  (`ChapterList.askForWords`), and test the field's part outside the dialog.
- **A dialog must hold what it is about.** The bookmark dialog first asked the player
  for its episode when Save was tapped; had Up Next moved on while the note was
  written, the bookmark would have gone to the wrong episode.
- **To see why a test spins**, `jstack` its "Gradle Test Executor" a few dozen times and
  count the callers, before trying variations of the test.
- **A row read before a network call is old by the time it is written.** The phone's
  refresh wrote the whole show back as it had been before the fetch: a speed chosen
  meanwhile was lost, and a show unfollowed meanwhile came back. Read again inside
  the transaction that writes. MockWebServer's `Dispatcher` can make the change while
  it answers, which reproduces it every time.

- **`captureToImage()` of an open menu draws the screen behind it**, as the menu is a window of its
  own. Its items can be tested (`hasAnyAncestor(isPopup())` tells them from the page's texts); to see
  it, use an emulator.
- **`hasScrollAction()` finds sideways scrollers too**: a row of chips above a list makes
  two. Use `hasScrollToNodeAction()` for the list.

## Android build (AGP 9)

- **An "unresolved reference" to a file that is there** can be a stale incremental
  compile, after several files changed at once: compile again before looking for a cause.

- AGP 9 has **built-in Kotlin**: do not apply `org.jetbrains.kotlin.android`.
  Configure the compiler with the `kotlin { compilerOptions { … } }` block.
- Compose libraries from BOM 2026.12 require **compileSdk 37.1 or later**. Use
  the minor-level DSL: `compileSdk { version = release(37) { minorApiLevel = 2 } }`,
  and install `platforms;android-37.2`.
- The framework has no `Theme.Material.DayNight.NoActionBar`. Use
  `Theme.Material.Light.NoActionBar` with a `values-night` override.
- `createComposeRule()` in `androidx.compose.ui.test.junit4` is deprecated;
  use `androidx.compose.ui.test.junit4.v2.createComposeRule`. With Kotlin
  warnings as errors the old one fails the build.
- In AGP 9, `./gradlew test` runs debug unit tests only.
- A pure JVM module is invisible to `:app`'s lint unless it applies
  `com.android.lint`.
- AGP installs missing SDK packages on its own once the SDK's licence is
  accepted: on an Android Studio SDK without them, the first build added
  `platforms;android-37.2` and build tools 36.0.0 (the version AGP 9.5.3
  uses), with no `sdkmanager`. `build-tools;37.0.0` is not required.

## Drive sync

- **Room's `@Upsert` notifies observers even when nothing changed.** Its
  triggers fire per row written, values or not. Sync's change trigger listens
  to those notifications, so code that may write a row unchanged (applying a
  merged record, say) compares first and skips the write; otherwise every sync
  schedules another.
- **A record's feed caches are not the record's to impose.** Taking a synced
  show's title or artwork from Drive over the one this device read from the
  feed makes refresh and sync overwrite each other forever. Keep the local
  copy when there is one (`SyncRecords.toPodcast`).
- **Never move a change clock backwards.** Correcting a fast device clock by
  Google's time can stamp a new edit earlier than the same device's previous
  edit, which the merge then keeps. `CorrectedClock` only moves forward.
- **Play services' `AuthorizationClient` never shows UI from the background.**
  A sync that gets `hasResolution()` must stop and ask for "Sign in again" in
  the foreground; only an Activity can launch the PendingIntent.
- **JUnit 4 rejects a test that returns a value** ("should be void"):
  `fun x() = runBlocking { …; someCall() }` returns whatever the last call
  does. Write `runBlocking<Unit>`.
- **Backticked Kotlin names cannot hold `;`** (nor `.`, `:`, `/`, `[`, `]`,
  `<`, `>`), which test names written as sentences run into.
- A test that plays a second device by calling `tearDown()` then `setUp()`
  must create its coroutine scope in `setUp()`: the first `tearDown()`
  cancelled the old one, and launches into a cancelled scope silently do
  nothing.

- **Revoking a Google token signs out every client in the Cloud project**, not
  only the one that asked (Google's "OAuth 2.0 for Desktop Apps", December
  2026); Play services' `revokeAccess` is such a revocation. Both apps only
  forget their own token. Google then still remembers the consent, for every
  account that gave one: ask for the account when connecting, and name it when
  renewing (`setAccount`; `SELECT_ACCOUNT` overrides it).
- **A fingerprint taken after a sync can hide a change.** Something saved while
  the files were uploading is in the fingerprint but not on Drive, so the next
  "did anything change?" says no. The Mac counts changes during the run
  (`ChangeBell.count`); the phone, whose change signals come late and include
  sync's own writes, digests what the merge of each file read and wrote.
- **A paused player holds an old place.** Saving it again on quitting, or when
  another episode starts, writes it over the newer one sync brought, with a
  newer time, and turns a finished episode back into an unplayed one. Pausing
  and seeking already save at once, so leaving saves only what was playing.
- **Take only the id and secret from Google's client file**: it also names the
  token address, and a doctored file could have the secret sent elsewhere.

## Porting the contracts to Swift (apps/apple)

- **Swift's `String` equality is canonical equivalence.** `"é" == "e\u{301}"`
  is true, and so is `Set(["é"]).contains("e\u{301}")`: a dictionary keyed by
  `String` merges two keys the contract keeps apart. Key and compare with
  `ExactString` (UTF-8 bytes); its `<` is also the contract's code point order.
- **CR LF is one `Character`, and `Regex` matches Characters by default.**
  Run text through `unicodeScalars` and give every `Regex`
  `.matchingSemantics(.unicodeScalar)`; `\d` matches any Unicode digit, so
  spell `[0-9]`.
- **Foundation's Gregorian calendar is not proleptic**: it switches to the
  Julian calendar before 15 October 1582. The contract allows year 1, so
  `Instant` does its own date arithmetic (days from civil).
- **`Double.description` gives the shortest round-trip digits** (SwiftDtoa),
  only laid out differently from ECMAScript (`1e-07`, `1e+16`). Take the
  digits apart and lay them out again; do not use `JSONEncoder`.
- **`XMLParser` (libxml2) differs from expat in three ways that matter**:
  it decodes by the declared encoding (rewrite the declaration to UTF-8 before
  handing it UTF-8 text), it accepts an unbound prefix (`<foo:bar/>`), and
  with any DOCTYPE present it drops an undefined entity (`&nbsp;`) silently.
  With `shouldProcessNamespaces`, prefixed attributes keep their prefix in the
  dictionary (`it:b`, `xml:lang`) and `xmlns` declarations are left out.
- **Apple's windows-1252 converter maps the five unassigned bytes** (0x81,
  0x8D, 0x8F, 0x90, 0x9D) where Java and Python fail; decode it by hand. The
  IANA name `Shift_JIS` goes through `CFStringConvertIANACharSetNameToEncoding`
  (0x0A01); `String.Encoding.shiftJIS` is CP932.
- **Swift 6 static `Regex` values** need `nonisolated(unsafe)` (they are not
  `Sendable`); a struct holding one is `@unchecked Sendable`.
- **Swift Testing names**: backtick function names (raw identifiers) need Swift
  6.2; use `@Test("…")` display names so older toolchains still build.
- **Mutation-check a new port**: break one rule on purpose (sort keys by
  `String <`, skip the encoding rewrite) and confirm a fixture fails, then put
  it back. Both checks did fail as they should when this port was written.

## Search: the directory, pasted links, Spotify (`fixtures/directory/`)

- **Spotify's oEmbed endpoint gives the latest episode's title for a show**,
  not the show's name (checked December 2026). The show page's `og:title` is
  the name and its `og:description` reads `Podcast · <publisher> · …`; an
  episode page's description reads `<show> · Episode`. Ask for English
  (`Accept-Language: en`), or "Podcast" comes translated.
- **The iTunes Search API**: shows only on Apple Podcasts (subscription shows)
  have no `feedUrl`; a lookup of an id that is not a podcast answers
  `resultCount: 0`; a client over about 20 requests a minute gets 403. The
  answers carry `kind: podcast` for shows, so check it: a lookup can answer
  with an artist or an episode.
- **`URLComponents` does not encode `+` in a query value**, and the API reads
  it as a space, so "C++" searches for "C". Replace `+` with `%2B` in
  `percentEncodedQuery`.
- **Python's `str.strip` and `str.split` are not Unicode `White_Space`**: they
  also strip U+001C to U+001F. The reference spells the 25 characters out;
  Swift's `properties.isWhitespace` is the property. Likewise `str.lower()`
  folds the Kelvin sign into `k`: lower ASCII only (`ascii_lower`) when a rule
  says "ASCII".
- **Python's `bool` is an `int`**: a reader that wants a JSON integer must
  refuse `True` by name.
- **Kotlin's `trim()` is not Unicode `White_Space` either**: `Char.isWhitespace`
  counts U+001C to U+001F and leaves out U+0085 (NEL), and `lowercase()` folds
  the Kelvin sign into `k` (and `startsWith(ignoreCase = true)` matches it with
  `K`). `:core:model`'s `Text` has the exact rules; use them for anything a
  fixture checks.
- **OkHttp's `addQueryParameter` encodes `+` as `%2B`**, so the Android client
  needs none of the Mac's `URLComponents` workaround.
- **JUnit test names in backticks cannot hold `;`** on the JVM ("Name contains
  illegal characters"); use a comma.
- **`re.finditer` keeps scanning right after each match**, so a `<meta` inside
  another tag's attribute value is found too; a Swift port that resumes after
  the end of the tag would differ. Resume where the reference does.
- **Swift Testing's `#require` cannot nest** (`try #require(X(try
  #require(y)))` is "recursive expansion of macro"): bind the inner value
  first.
- **Mutation-check every rule a fixture is meant to hold**: breaking "the
  first part is `Podcast`" passed every case until a page in another language
  was added.

## The Spotify import (`fixtures/spotify-import/`)

- **Spotify compares a loopback redirect without its port** in a PKCE request:
  register `http://127.0.0.1:8888/callback` (the dashboard wants a port), then
  listen on any free one with the same path. `localhost` is refused.
- **Reading the library needs `user-library-read` alone** (checked December
  2026); `user-read-playback-position` is only for resume points. An app on the
  Personal tier needs an owner with Spotify Premium.
- **`Retry-After` can be hours** when a quota, not a rate limit, is spent. Wait
  out a minute; tell the owner about more. A spent quota says `"reason": "QUOTA_EXCEEDED"` in
  the 429's body: do not ask again however short the wait. The quota is unpublished and
  shared by all apps of one developer account.
- **"Your Episodes" is the library, not a playlist**: `PUT /v1/me/library?uris=spotify:episode:…`
  (40 at once, `user-library-modify`). Since February 2026 it stands in for `PUT /me/episodes`, which
  personal apps no longer have; a search gives 10 results at most, and shows have no `publisher`.
- **The same request follows a show** (`spotify:show:…`), and one request may mix both.
- **Neither a search nor a show's list says which show an episode is of**; `GET /episodes/{id}` does.
- **With PKCE every renewal brings a new refresh token and ends the one before.** Two renewals at
  once, or one whose answer is not kept, end the sign-in. It ends after six months anyway.
- **A near match by date can be the wrong episode.** Sorting candidates by date
  first gave "Morning Brief 101" for a saved "Morning Brief 102" whose own date
  was a day off (UTC against the publisher's evening), and "Part 2" for a "Part
  1" that had left the feed. Exact titles first, and numbers must agree.
- **A near name can be another show.** The real directory answers "Hardcore
  History" with "Hardcore Historians", by someone else, at 0.857: past the
  threshold. A near name now needs a publisher that agrees. No invented case had
  shown it: try matching rules on real names before trusting them.
- **`difflib.SequenceMatcher` drops frequent letters past 200 characters**
  (`autojunk`), so long titles scored lower than they should. Turn it off.
- **`str.casefold` has no counterpart in Swift or Kotlin.** Take each scalar's
  lower-case mapping and settle sharp s and the final sigma by hand; that agrees
  with the reference on every assigned character (checked once, all 149,877).
- **Python's `round(x, 3)` and C's `%.3f` round alike** (the exact value, halves
  to even); `(x * 1000).rounded() / 1000` does not always.
- **A fixture can pass for another rule's reason.** "Exact beats near" was first
  tried with 101 and 102, which the numbers rule alone tells apart: the mutation
  check showed that nothing held the order. "Part One" and "Part Two" do. It
  happened again with the publisher rule: run a new case against the old code
  first, and see it fail.
- **A mutation that does not compile proves nothing** (an unused variable is an
  error here): read why the run failed before counting it as caught.

## SwiftData (the Mac library)

- **Setting a property marks the row changed, even to the same value**, and
  every changed row is written and announced on save. Compare first
  (`AssignsChanges.assign` in `LibraryStore.swift`); this is the SwiftData side
  of Room's `@Upsert` lesson under "Drive sync".
- **Do not name a model `Progress`**: it collides with `Foundation.Progress`
  in every file that imports Foundation. The model is `ListeningProgress`.
- **A `[String: …]` dictionary merges canonically equivalent keys** (see
  "Porting the contracts to Swift"), while SQLite, `#Unique` and `#Predicate`
  compare bytes. Index rows by `ExactString` in memory, or two feed items the
  database keeps apart become one.
- **`#Unique` and `#Index` need macOS 15**, SonicKit's minimum. SwiftData's
  macros build under `swift test` with Xcode's toolchain, in Swift 6 mode with
  warnings as errors, with no extra package dependency.
- **Read what another context saved with a fresh `ModelContext`** in tests:
  an object already registered in a long-lived context may not show the save
  yet. `Fixture.read` in the library tests does this.
- **A stub `URLProtocol` drives the real `URLSession`**, redirects included:
  `client?.urlProtocol(self, wasRedirectedTo:redirectResponse:)` reaches the
  task delegate's `willPerformHTTPRedirection`. Swift Testing runs tests in
  parallel, so the stub's shared table is keyed by URL and each test uses its
  own host.
- **Queries in a list's rows add up.** SwiftData runs every live query again
  after every save. With five queries a row and every row built (see `List` and
  `if` under "SwiftUI on the Mac"), a 600-episode playlist took 1.75 s to open
  and held the main thread for 250 ms at each progress save (every 15 s of
  playback); one set of queries for the list made that 0.28 s and 55 ms (Debug
  builds). Look a list's rows up together (`EpisodeLookup`), and time a long
  list before calling a new one done.
- **`#Predicate { keys.contains($0.guid) }`** with a captured `[String]` works
  as SQL `IN` and compares bytes, so a decomposed "é" does not match a composed
  one. It cannot match on pairs: fetch by one key and file the rows by both.
- **Do not delete and insert the same unique key in one save.** Move the rows
  that stay and delete only those that go (`editPlaylist`, `writeQueue`).
- **`Int64(someDouble)` traps when the value does not fit**, where Kotlin's
  `toLong()` saturates: a valid playlist file can say `"durationSec": 1e300`.
  Use `Int64(exactly:)` on any number read from a file.
- `NSBackgroundActivityScheduler`'s completion handler is not `Sendable`;
  carry it into the `Task` that finishes the work in an `@unchecked Sendable`
  box (`CompletionBox`). The scheduler is macOS-only: fence it with
  `#if os(macOS)` so SonicKit still builds for iOS.

- **A fetch over a context with unsaved inserts goes through them all.** One
  look-up per record while inserting 5,000 took 7 s, and 1.7 s with every
  look-up done first (`Episode.withGuids`, 500 keys at a time).
- **A custom migration stage logs "Migration was completed by another client"** for every
  store it opens, and it is not clear that this is harmless. A change of data that can be
  made in use, once, is better made there: keep the stages additive.
- **An enum case named `none` is a trap**: `switch` over an optional of it does not
  compile, and `result == .none` on an optional compares with nil.
- **`FetchDescriptor` without a sort gives any order**: sort (or put in
  canonical form) before hashing what it returns.
- **A `@ModelActor` can hold more stored properties** if they are `nonisolated
  let` with a default value; the macro still writes the initialiser.

## SwiftUI on the Mac

- **`List` rows need ids unique across sections.** The same SwiftData object
  in two sections (an episode in "Continue listening" and in its show's open
  group) gave two rows one identity, and the list drew one row's content in
  the other's place, artwork and all. Give rows string ids that include the
  section (`HomeRow.id`).
- **`Text("https://…")` is Markdown**: a `LocalizedStringKey` turns a URL into
  a link, so a text field's example prompt came out blue. Use
  `Text(verbatim:)` for literal addresses.
- **A window built in a test from `NSHostingController` shows "Untitled"**:
  `sceneBridgingOptions = [.toolbars, .title]` brings the toolbar over but
  not the navigation title. The app's own `WindowGroup` window does show it;
  capture that one (the first visible window of `NSApp`) to check titles.
- **Hosted test results**: Swift Testing's output does not reach
  `xcodebuild`'s console from a hosted target. Read the counts from the
  result bundle: `xcrun xcresulttool get test-results summary --path <xcresult>`.
- `os.Logger` info and debug lines are not persisted, so `log show` after the
  fact finds nothing from a short run; use `log stream` while it runs.
- **A `List` row's separator lines up with the row's last text by default**:
  a search result whose button turned into a "Following" label had its
  separator start under that label. Pin it with
  `.alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }` on the text.
- **A `NavigationLink` in a `List` row ignores `.buttonStyle(.bordered)`** and
  draws as plain text; use a `Button` that appends to the path.
- **`.foregroundStyle(.tint)` on a button's label does not dim when the button
  is disabled**: read `@Environment(\.isEnabled)` and choose the style.
- **A `List` row whose body starts with an `if` makes the list build every
  row**: it cannot tell how many rows each element is without building it. Of
  600 rows, 13 were built with a plain row, all 600 with an `if`/`else` at the
  top, and 13 again with the `if` inside an `HStack` (macOS 27). Give a row one
  container.
- **Several `.sheet`s, `.alert`s, `.confirmationDialog`s and `.fileImporter`s
  on one view all work** on macOS 27 (checked by reading the window's
  `attachedSheet`), whatever older advice says about the last one winning.
- **A sidebar section header reaches further right than its rows**: a button at
  its end needs trailing padding to line up with the rows' badges.
- **`.searchable` on a `NavigationSplitView`** puts the field in the toolbar;
  `.searchFocused` (macOS 15) and an Edit-menu command give it ⌘F. SwiftUI's
  Edit menu has no ⌘F of its own to clash with. Its text-editing group ends
  with a separator, so a command added after it needs no `Divider`.
- **Typed throws need `do throws(E)`**: a plain `do` around a call that throws
  `DirectoryError` still catches `any Error`.
- **The app and its test target default to main-actor isolation** (Xcode 26's
  `SWIFT_DEFAULT_ACTOR_ISOLATION`): a test helper called from a `@Sendable`
  closure must be `nonisolated`.

- **`MenuBarExtra(isInserted:)` writes its value back on every pass, changed or
  not.** Bound to `@AppStorage`, directly or through a computed `Binding`, each
  write announces a change, which draws the scenes again, without end: the
  window appears, then the app freezes at 100% CPU (the main thread stays in
  `AppDelegate.makeMainMenu` and `MenuBarExtraController.updateButton`). Bind it
  to something that ignores a write of the same value (`MenuBarSetting`).
- **"The test runner hung before establishing connection" can mean the app
  hangs.** The loop above did that to the hosted tests. Leaving the menu-bar
  item out of the test host made the tests pass and shipped the freeze, which
  was in `main` for a day. Find out why a host hangs before working around it.
- **Tests do not launch the app as a person does**: the test host skips
  `AppModel.start`, the disk and the network. Before calling a change to scenes
  or start-up done, launch the real app. To keep away from the owner's library,
  build a copy with `PRODUCT_BUNDLE_IDENTIFIER=io.github.digster.sonic.<name>`:
  it gets a container of its own. Then watch `ps -o %cpu=` fall to 0, `sample`
  it if it does not, and quit it normally. macOS keeps its own stack traces of a
  freeze in `/Library/Logs/DiagnosticReports/Sonic_*.hang`.
- **Closure parameters of an `async` protocol method differ between the
  modules**: with the app's approachable concurrency, a conformance to a SonicKit
  protocol writes `@escaping @Sendable @concurrent (Int) async -> Void` where
  SonicKit's own says `@escaping @Sendable (Int) async -> Void`.
- **`ContentUnavailableView` offers its actions the width of its description**,
  so a long row of buttons is clipped or needs `.fixedSize()`: use a `Grid`.
- **A plain Space shortcut on a menu item would take spaces from text
  fields**, so play/pause on Space is a local key monitor that lets the key
  through while an `NSText` (the field editor) is first responder.
- **Swift's `Regex` has no lookbehind**: the timestamp rule's "not after a
  digit or colon" is checked on the scalar before the match
  (`ShowNotes.timestamps`).

- **`TextField(value:format:)` hands its value over only when editing ends**, which a
  click on a button does not do on the Mac: a number typed just before Save is lost.
  Bind the text and read the number from it (`SecondsField`).
- **`Text` ignores paragraph styles**: no hanging indents, no space between
  paragraphs. An `NSTextView` in an `NSViewRepresentable` has both, and one selection
  across it all; TextKit 1 built by hand gives an exact height in `sizeThatFits`.
- **A `Button` on a row's title takes the clicks a `List` needs** for selecting and
  dragging: it makes the table's gesture recognizers fail. `onTapGesture` does not (macOS 27):
  the tap acts, the row is selected, and a drag still begins. In a row that is a
  `NavigationLink` it is the other way round: with a tap both act, and two pages open. A
  `PrimitiveButtonStyle` can be either (`QuietLinkStyle`).
- **`.searchable(placement: .sidebar)` on the sidebar's list and another in the
  toolbar** work side by side, each with its own `searchFocused`. Rows the search
  hides stay selected: the `selection` binding is not written.

- **`.selectionDisabled()` on a sidebar's `DisclosureGroup`** reaches the rows inside
  it; `.selectionDisabled(false)` on those puts them back. `NSTableView`'s
  `shouldSelectRow` says true for every row all the same: select a row and read the
  binding to know.

- **"Failed to produce diagnostic for expression"** came from an optional closure made in
  the middle of a view (`.onMove(perform: ready ? move : nil)`): give it a name and a type
  first, and the list a function of its own.
- **A page that does not fill its pane takes its `safeAreaInset` bar with it** to the middle:
  give `ContentUnavailableView` an infinite frame before adding the inset.
- **A `safeAreaInset` around a `NavigationSplitView` does not reach the pages inside it.** The bar
  is drawn over them, and their scroll views end behind it (`contentInsets.bottom` is 0): the last
  lines of every page were out of reach while the player bar was up. Give the room inside each
  page (`PageFrame`).
- **Never keep a measured size in the `@State` of a view that holds much.** `onGeometryChange` wrote
  the pane's width into `RootView`'s, so its body ran for every step of a resize, and the sidebar's and
  the page's with it: SwiftUI does not skip a view that makes a `Query` in its `init`, though it is
  given the same as before. 14 to 31 ms of the main thread a step, and 10 to 15 with the size in an
  `@Observable` object that only the small views read which place something by it.
- **To find what a resize costs**, call `setContentSize`, `layoutIfNeeded`, `displayIfNeeded` and
  `CATransaction.flush()` in a hosted test, and take the main thread's own time
  (`CLOCK_THREAD_CPUTIME_ID`), in Release (`ENABLE_TESTABILITY=YES`). Measure a bare
  `NavigationSplitView` too: it takes 8 ms by itself (macOS 27), which no change of Sonic's can save.
  The glass was suspected and is not it: 0.6 ms, and the window's transparency nothing that shows.
- **SwiftUI's `Slider` is no `NSSlider`** in the window (macOS 27); its menus are `NSPopUpButton`s still,
  which tell a test where the player bar is.
- **What is put on a `NavigationStack` in a split view belongs to its first page** (macOS 27): a
  `safeAreaBar` or an `overlay` on the stack is gone as soon as a page is pushed. Something that
  stays over all pages has to be on the split view, and be told where the pane is:
  `frame(in: .global)` in the page is right for pushed pages too, and with the sidebar closed.
- **`safeAreaBar` fades what scrolls under it only if there is something in it.** `Color.clear`
  keeps the room, but text then shows sharp around a floating bar. `.glassEffect(.identity)` on it is
  enough; a `Text(" ")` brings the hard edge with its line, and `scrollEdgeEffectStyle` changes nothing.
- **The hard edge's line is as wide as the scroll view**, not as the bar: for a form narrower than
  the window ask for `.scrollEdgeEffectStyle(.soft, for:)`.
- **In a test's window glass looks as in a window that is not active**, greyer, whatever
  `isKeyWindow` says: judge its brightness in the app itself.
- **Glass over a solid page does not look like glass**: it shows only what is below it in the window.
  What makes a window translucent is an `NSVisualEffectView` with `.behindWindow` under everything,
  and pages without a background; SwiftUI's materials blur only what is in the window.
- **`CGWindowListCreateImage` draws a `.behindWindow` material a flat grey**, also when the window
  behind is in the picture. To see what a material does, put a picture into the window for the test
  and blend `.withinWindow`: it is the same material. Try a white and a black one, not only colours.
- **Materials differ far more than their names say** (macOS 27): over white in dark mode
  `.underWindowBackground` gives a grey of 98, `.fullScreenUI` 159 and `.hudWindow` 177, of 255.
- **`onChange` runs after what else happened in the same turn.** The window emptied its path when a
  search ended, and so also dropped the page for which the player bar had just ended it: a click
  on the episode led nowhere. Such a rule belongs in the model, where it runs at the change.
- **A page in a test's own window opens scrolled to its text**: the window gives the focus to the
  first view that takes it, the show notes. The app's own window opens it at the top.

- **Clicks can be tested** in a hosted window (`TestWindow.click`): post the button down, and 30 ms later up, with
  `NSApp.postEvent`. The table tells clicks from drags by gesture recognizers, so events sent in one go do
  nothing, and it wants a key window: a subclass that says it is. A drag sent this way
  becomes a real one and waits for the real mouse for ever; have `canDragRows(with:at:)` say no.
  Such tests run one after another (`WindowTests`) and wait for the window to be quiet
  (`TestWindow.settle`): with a fixed wait, one in five runs lost a click while a page was coming in.
  Hovering cannot be sent: SwiftUI asks where the pointer is.
- **Do not give a window its mouse events with `window.sendEvent`** (macOS 27). Two seconds after a button is let
  go, AppKit cancels gestures that are still under way as stuck ("Stuck gesture recognizers detected" in the
  log, category `Gestures`). After a click on something with `onTapGesture` it then also takes the next click
  for one, if its button is held down just then, in any window: 13 of 18 such clicks were lost, and none of 18
  through the app's queue, as real ones come. `NSViewGestureRecognizerIsExclusive` makes no difference.
- **A message about one test can come from the timing of the one before.** Look at what the log says in the
  seconds before a failure, and try the theory on every case there is: "the last test's gesture hung" fitted the
  one failure on CI, and not the runs that passed.

## Mac app and Xcode

- **Never wait on one of Swift's threads.** There is one for each core, and the queues that
  AVFoundation answers on draw on the same supply. `copyNextSampleBuffer()` called from as many
  tasks as there are cores takes them all, and nothing goes on, ever. GitHub's Macs have three
  cores: three tests were enough, and the job hung for six hours; a Mac with 14 never showed it.
  Such work goes through `BlockingWork` (a queue of its own). To see a hang like this at home,
  start twice as many tasks as `activeProcessorCount`.
- **To find out where a job hangs on GitHub**, push a throwaway workflow that runs the tests in
  the background, waits a minute, then runs `sample <pid>` and prints the stacks. The log of the
  tests is no help: they all start, and the last name in it is only the last to start.
- **A Mac job that hangs takes the next ones down**: there are few `xcode-27` runners, and a run
  that finds none in 15 minutes ends as failed, without a step. Hence `timeout-minutes`.
- **GitHub's `xcode-27` runner label** (arm64, macOS 27) carries Xcode 27, so
  CI can build an app that targets macOS 27. SonicKit asks only for macOS 15
  so its tests run on any image.
- **A hand-written `project.pbxproj` works** with objectVersion 77 and
  synchronized folders; check it with `xcodebuild -list`. Without a shared
  scheme in `xcshareddata/xcschemes`, `xcodebuild test` has nothing to run on
  CI.
- **Hosted tests run inside the app's sandbox**: what a test writes lands in
  `~/Library/Containers/io.github.digster.sonic/Data/tmp/`, and `print` output
  does not reach `xcodebuild`'s console. Debug builds carry a read-only
  `temporary-exception` entitlement, which is why tests can read `schema/`.
- **To look at a screen with real data**, the throwaway test can build its
  own `AppModel` over an in-memory library and follow real feeds with the
  real fetcher (the sandbox allows outgoing connections), then host
  `RootView` in its own window. The owner's library is never touched.
- **A test's pictures come out as attachments.** `Attachment.record(bytes, named:)` in the
  test, `-resultBundlePath` for `xcodebuild`, then `xcrun xcresulttool export attachments`. The
  app's container, where files used to be picked up, can be closed to a terminal by macOS.
- **To look at a screen without screen access**, add a throwaway hosted test:
  wait for the app's own window in `NSApp.windows` (it is really on screen),
  then `cacheDisplay` the window's frame view to a PNG. `ImageRenderer` draws
  `List` and split views as placeholders, and `cacheDisplay` cannot draw
  vibrancy (the sidebar's background and selected row come out empty or
  black): render the sidebar's `NSTableView` alone, and check
  `numberOfRows`. An appearance change needs a second of run loop before the
  capture, and still mixes old and new colours. Delete the test and images
  afterwards.
- **A publisher's server can send a damaged feed for hours**: a large one at Megaphone broke off
  inside its gzip data (URLSession says "cannot decode raw data", -1015), and asked for without
  compression it ended early, elsewhere each time, with status 200 and no error. Never take what came
  through of it: episodes would seem to have left the feed. `gzip -t` on curl's download tells.
- **A rule can be held by the wrong thing in a test**: a show without a name was left out for that,
  not for its unread feed, which nothing checked until the rule was broken on purpose.
- **A sidebar's text is dimmed in a window that is not active**, so in a render a name and the grey line
  under it look alike. Give the window `isKeyWindow` and `isMainWindow` true before judging colours.
- **A menu opened in a test can wait for ever.** Its tracking loop holds the main thread, and
  `cancelTracking()` from `didBeginTrackingNotification` can come too early to end it.
  `NSHostingMenu(rootView:)` makes the same items without opening anything: `update()`, then read
  `items`. SwiftUI's accessibility tree is empty in a test, so it is no way to find a control either.
  The items do not keep their menu: hold on to it, then `performActionForItem(at:)` chooses one.
- **A `Menu` without a border is an `NSPopUpButton`**, so a test that looks for one in the whole
  window finds the sidebar's too. Look inside the pane that is meant.
- **With `.buttonStyle(.borderless)` AppKit draws such a menu's label, and its symbol cannot be seen in
  a dark sidebar.** With `.plain` SwiftUI draws it. `cacheDisplay` showed the symbol all the same.
- **A window of the test's own can be captured as the screen composes it**, materials and all, and
  without permission: `CGWindowListCreateImage` with the window's number, looked up with `dlsym`, as
  the SDK no longer has it. Prefer it to `cacheDisplay` for anything in the sidebar.
- **The real Settings window opens in a hosted test** through its menu item: find "Settings…" in
  `NSApp.mainMenu?.items.first?.submenu`, then `NSApp.sendAction(item.action!, to: item.target, from: item)`.
  Only there does a `TabView` become the toolbar's tabs; in a window of the test's own it does not.
- **`swift format`** ships with the toolchain (`swift format lint --strict`);
  its default indent is 2 spaces, so `apps/apple/.swift-format` sets 4.

- **The Keychain works for an app signed to run locally**, in its sandbox: use
  the login Keychain (no `kSecUseDataProtectionKeychain`, which wants a team's
  entitlement). macOS knows such an app by the build's own fingerprint, so each
  new build is asked about once. Replace the item (delete, add) rather than
  update it, and call it off the main thread: it blocks while macOS asks.
- **The Mac's local network permission goes by the code signature** (Apple's TN3179), and is
  unreliable for an app signed to run locally, whose signature is another with every build.
  Anything that browses Bonjour or connects to a device in the house needs an Apple-issued
  certificate first (a free account's will do), `NSLocalNetworkUsageDescription`, and its
  service types in `NSBonjourServices`. Nothing in Sonic for the Mac does so yet; `dns-sd` in a
  terminal is allowed as it is, and proves nothing about the app.
- **Listening on 127.0.0.1 needs the sandbox's incoming connections**
  (`ENABLE_INCOMING_NETWORK_CONNECTIONS`), which `swift test` cannot show, since
  it runs outside the sandbox: check with a hosted test.
- **`-only-testing` wants a Swift Testing function's parentheses**
  (`SonicTests/Suite/name()`); without them it runs nothing and still succeeds.
- **`cacheDisplay` draws an alert black** (its panel is translucent): read the
  text of the `NSTextField`s and `NSButton`s in `window.attachedSheet`.

- **An empty `AppIcon` set builds without a warning**, and the app gets
  macOS's blank placeholder: its Info.plist simply has no `CFBundleIconName`.
  `AppInfoTests` now looks for it.
- **A new icon can stay invisible after an install.** An incremental build
  changes files deep in `Sonic.app` but not the app folder's own date, and
  `ditto` keeps that date; the Dock and Spotlight go by it and showed the old
  icon while Finder had the new one. `mac.sh install` touches the app and
  registers it again (`lsregister -f`). A Dock that already holds the old
  picture needs `killall Dock` once.
- **Every build registers its app with macOS**, throwaway copies included, and
  they stay registered after the files are gone (17 "Sonic"s in December 2026).
  After a check in a scratch folder, `lsregister -u <path>` the copy. Folders
  named `.noindex` keep builds out of Spotlight.
- **An `.icon` document needs no project entry**: in the synchronised `Sonic/`
  folder it is picked up by its name, `AppIcon`
  (`ASSETCATALOG_COMPILER_APPICON_NAME`), and Xcode also makes the `.icns`.
- **Clear and tinted icons keep only brightness**, so a coral shape beside white
  ones turns into the dimmer of the two. Give such layers a `tinted` fill.
- **`ictool` writes Display P3 PNGs.** Read as sRGB they look washed out;
  convert before judging colours (`magick in.png -profile "sRGB Profile.icc"`).

- **macOS ties permissions to the signature**: the local network's, the Keychain's. A build signed to
  run locally has a new one each time. Signing by hand (`CODE_SIGN_STYLE = Manual`) with an Apple
  Development certificate needs no provisioning profile, as nothing Sonic uses is restricted, and
  hosted tests still load.
- **The build settings in a target win over its `.xcconfig`**, so a setting that a private file is
  to change must not be in the project at all. `#include?` leaves out a file that is not there.
- **`log` is a builtin of zsh**, so `log show …` in a script prints nothing of use, or "too many
  arguments". Call `/usr/bin/log`.
- **`UserDefaults` reads launch arguments**: `open App --args -some.key "<hex>"` gives a copy of the app
  a setting (this one as `Data`) without touching its container.
- **The app's container cannot be read from a shell** (macOS protects other apps' data). Pictures from
  a throwaway test come out as attachments: `Attachment.record`, then `xcrun xcresulttool export
  attachments`.

## Testing playback

- **A `SimpleBasePlayer` fake reads its first state lazily**, on the first
  call that needs it. Change the fake's fields (an error, say) before anything
  has read the state and that change *is* the first state: `invalidateState()`
  sees nothing new and no listener hears of it. Read a property (such as
  `playbackState`) once after adding the listeners, then change it.
- **Robolectric's `bindService` connects with a null component name**, which
  Media3's `MediaController` dereferences (NPE). Do not build a real
  controller in a unit test; `PlayerConnection` takes its controller builder
  as a parameter instead.
- `androidx.annotation.OptIn` only covers Android's `@RequiresOptIn` APIs
  (Media3's `UnstableApi`). Kotlin's, such as `ExperimentalCoroutinesApi`,
  need `kotlin.OptIn`; write both when a class needs both.
- **A test that fails only on CI is not slow until that is shown.** The Mac's speaker was asked 0 times
  where 4 were expected, while its neighbours in the suite finished on time: a slow machine gives fewer,
  none means that it never began. Two messages had changed places, and in one order the app never asked.
- **`taskpolicy -b swift test --skip-build --filter …`** runs tests at background priority, which brings
  out on this Mac the orders that CI's runner meets. Wait for what has to have happened (`eventually`),
  not for a time in which it should have. (Several `swift test` on one build folder wait for each other.)
- **`withKnownIssue` keeps a bug that is not to be fixed yet**: the test passes while the bug is there, and
  fails once it is gone.

## Playback on the Mac (AVFoundation)

- **A local file that is not there does not fail as "file not found".**
  `AVPlayerItem` fails with `AVFoundationErrorDomain` -11800 over an
  `NSOSStatusErrorDomain` -17913 (macOS 27), nothing that names the file. To
  tell a removed download from a broken one, check the file
  (`AVPlayerEngine.isGone`); a test loads a missing file on the real engine.
- **KVO in Swift 6**: `player.publisher(for: \.timeControlStatus)` with
  `.receive(on: DispatchQueue.main)` runs its `sink` on the main queue, which
  satisfies a `@MainActor` class's isolation; a plain `observe(_:changeHandler:)`
  closure inherits the main actor and traps if AVFoundation calls it from
  another thread. The periodic time observer takes `queue: .main`, and its
  `@Sendable` block uses `MainActor.assumeIsolated`.
- **Tests that start a `Task` need a handle on it.** Yielding a few times
  passed once and failed the next run; `Player` keeps its last background
  step (`background`) so `flush()` awaits it, and the test was then stable
  over repeated runs.
- **Mutation checks need git to restore.** `git checkout -- file` restores
  nothing for a file not yet committed: copy it aside first.
- **AVFoundation cuts files, not streams.** `AVAssetExportSession` on an https address fails
  with `AVFoundationErrorDomain` -11838 ("not supported for this media"), though the same asset
  plays. Fetch the file first: a 13-minute episode took 0.7 s, cutting included. Media3's
  Transformer does cut a stream, and fetches only the stretch.
- **`URLSession.download(from:delegate:)` tells its delegate nothing about progress**, only
  that the task was made: keep the task and look at its `progress`.
- **`cancel()` does not wait.** A `Task` that reports progress beside the work can be inside its callback
  when it is cancelled, and that report then comes after the last one. `async let` in a function around the
  work is cancelled and waited for when it returns or throws (`AudioFetcher.download`). To test it, hold the
  callback until the last word, but not for ever: the right code waits for it.
- `AVAudioFile` writes a test tone to a CAF file in a few lines, so the real
  engine can be tested on a real file without playing anything aloud.
- **`URLProtocol` is not `Sendable`, and saying `@unchecked Sendable` on a
  subclass is now an error** ("inherits an unavailable 'Sendable'
  conformance"). A stub needs no conformance: keep its tables in static
  `Mutex`es. An incremental build hid the error until a new test file
  recompiled the module.
- **A stub `URLProtocol` drives `URLSession` download tasks too**, response
  headers and all, so `Downloader` runs for real in tests.
- **A download task's file must be moved inside `didFinishDownloadingTo`**:
  the session deletes it when the callback returns, before
  `didCompleteWithError` runs.

- **The real `PlaybackService` runs under Robolectric**, ExoPlayer and all:
  `Robolectric.buildService`, then `onGetSession(createTestOnlyControllerInfo(…))`
  for the player, with a test `Application` as `PlaybackEnvironment.Provider`
  (`PlaybackServiceSyncTest`). Destroy it after each test ("Session ID must be
  unique" otherwise), and never `runBlocking { flow.emit() }` on the main thread
  to a collector that runs there: it deadlocks. Use a buffered flow and `tryEmit`.
- **A seek starts an episode that has ended**: ExoPlayer keeps `playWhenReady`
  true at the end, so pause before moving one nobody asked to play.

- **AVPlayer plays an `AVComposition` of hundreds of cuts without a hitch**, and it is
  quick: 300 cuts are built in half a millisecond, ten minutes of AAC decode in 0.23 s
  (`AVAssetReader`), and read back each sound is within 5 ms of where it should be. No
  engine of our own was needed to shorten pauses.
- **An item that replaces another reports 0 first**, before its start seek is done. Taken
  for the episode's place, that would be saved.
- **`AVURLAssetPreferPreciseDurationAndTimingKey: false` is not the same as leaving it
  out**: a CAF file then fails to load (-11800 over -17770, macOS 27). Add the key only to
  say yes.
- **A test that fails "now and then" may have found a race.** One that waited for the
  trimmed episode and its length failed two times in six: the length was lost whenever
  the trimmed one took over first. Look for what is lost before giving a test more time.
- **`AVAudioFile` finishes its file when it is let go**: a global in a script never is,
  and the file "may be damaged" (-11829). Write it in a scope of its own.
- **A test of playback should not look at the clock**: under load, a second goes by before
  sound starts. Count the periodic reports, which follow the time played.
- **A smoothed level lags behind a pause**, and a gain that follows it turns the pause up
  before the gate shuts. It falls at a known rate then (4.34 dB per time constant), which
  tells a pause from a quiet voice.

## macOS's speech recognition and language model

- **`AVAudioFile` gives up on some MP3s of varying bit rate** ("eofErr", after reading all of
  it), and with it `SpeechAnalyzer`'s own way of reading a file. `AVAssetReader` reads them. Give
  each piece its time (`AnalyzerInput(buffer:bufferStartTime:)`).
- **`permissiveContentTransformations` is for plain-text answers only.** With `@Generable` the
  default guardrails apply, and an episode about politics fails with "May contain sensitive
  content".
- **What the model says changes with where a window begins.** The same ad was found with 700 words
  to a window and cut in half with 800. Put what is looked for in the middle of the window.
- **Shown its earlier answers, it copies them**: six chapters in a row had one title. Ask for
  things that must differ in one question.
- **Told what an episode is about, it says that of every part.** Give it the description to judge
  ads and to spell names, not to take notes.
- **An episode about advertising is the test for finding ads.** Three shows with real ads said
  nothing of the rules that one of quoted commercials needed.
- **`AssetInventory.status` says `supported` for a language that is installed** until it is
  reserved; ask for `assetInstallationRequest`, which is nil when there is nothing to fetch.
- **Neither needs a permission or an entitlement** for a file, in the sandbox too.

- **An ad's end is where a silence follows its last cue.** "Within five seconds of the web
  address" took the next show's "Hello, it's Justin" along; only a real episode showed it.

## Playing by a length (both apps)

- **Two devices' copies of an episode are told apart by their length**, which every player found
  the same within 0.2 s for four real MP3s. A length that is only claimed proves nothing: a cast
  player on the phone answers `getDuration` with the feed's until the speaker knows better, and no
  event comes when the two happen to be equal.
- **What a device fetched is not what it made.** The device that received a transcript took it for
  its own and sent the old text back over the new one. Where a file has one author, keep on the
  row who that is.
- **A removal marker is only as fresh as the last merge.** Files of removed records are put in the
  bin after the merge: before it, a marker about to be cleared deleted a file just made.

## Testing on the phone (adb)

- **No "Allow USB debugging?" prompt on the S22 Ultra** while its USB mode is
  "Charging phone only": `adb devices` says `unauthorized` forever. Switching
  "Use USB for" to "Transferring files" brought the prompt up.
- **Samsung's Secure Folder is Android user 150**, and `adb shell` may not
  touch it: `pm list packages` fails with "Shell does not have permission to
  access user 150". Pass `--user 0` to `pm`, `am start` and `adb install`.
- **Drive the release build with uiautomator.** Compose exposes text and
  content descriptions to `uiautomator dump`, so a node's bounds give tap
  points (`input tap`); `input draganddrop` reorders lists; media keys
  (`KEYCODE_MEDIA_FAST_FORWARD`, `KEYCODE_HEADSETHOOK`) reach the session;
  `dumpsys media_session` gives state, position, speed, custom actions and
  errors without any debug build.
- **Cut the network for Sonic alone** instead of flight mode, which would
  also drop the owner's other connections:
  `cmd connectivity set-chain3-enabled true`, then
  `cmd connectivity set-package-networking-enabled false io.github.digster.sonic`.
  Check `get-chain3-enabled` first and put both back afterwards.
- **A periodic WorkManager job cannot be forced early**:
  `cmd jobscheduler run -f` reaches WorkManager, which delays work run before
  its schedule. Instead set the interval to 15 minutes in Settings: UPDATE
  keeps the first enqueue time, so a job first enqueued over 15 minutes ago
  runs at once (`refresh (SCHEDULED)` in the log).
- `input text` into a Samsung keyboard may change letter case (an address
  arrived as `HTTPS://RSS.…`); the app accepted it, but check fields typed
  this way.
- **`adb shell input` starts a JVM**, about 0.3 s per command, so a key sent
  "right after" an `am start` arrives late. To leave an activity faster, start
  the launcher with `am start -a android.intent.action.MAIN -c android.intent.category.HOME`.
  Even so, `PlayerConnection` drops a released connection without a log line,
  so a device run cannot show whether that race was hit; the JVM test covers it.
- Read the session from `dumpsys media_session`: the first `position=` is the
  playback position (the second is buffered). The player's scrubber is the
  node with class `android.widget.SeekBar`; `input swipe` along it seeks.
- Mute media while testing (`cmd media_session volume --stream 3 --set 0`)
  and put the owner's level back afterwards.
- The Large top app bar collapses as Home scrolls and covers the first row's
  title: tap the row's other text, which is the same button.
- `scripts/android.sh install` does the install with `--user 0`, and
  `install --debug` swaps in the debug build (same key, same library) for a
  pass that needs debug logs.
- `pm clear --user 0 io.github.digster.sonic` returns the app to a fresh first
  run and revokes its notification permission; the battery exemption stays.
  Clear test data before Drive is connected: synced history never shrinks.

- **`adb shell input text` reads `%s` as a space**, so "99% invisible" types
  as "9 invisible"; and text typed straight after clearing a field can lose a
  character while the keyboard restarts. Wait a second after clearing.
- **An emulator that stays `unauthorized`** after the adb server was stopped: `adb kill-server`, then
  `adb start-server`.
- **An emulator for a quick check without the phone**: boot it with
  `-no-window -no-audio -no-snapshot -read-only` (headless, and nothing it
  writes is kept), then drive it with `uiautomator dump` and `input tap` as
  on the phone; `adb emu kill` stops it.
- **To give the emulator a library**, use the debug build: stop the app, copy `databases/sonic.db` and
  its `-wal` out with `run-as`, add rows with `sqlite3`, checkpoint, copy it back and delete the
  `-wal` and `-shm`. A row in `downloads` needs its file in `Android/data/<app>/files/Podcasts` before
  the app starts: opening it clears records without a file, and files without a record.

## The review app (Textual, `tools/`)

- **A worker's result is not on screen when the worker finishes.** Thread
  workers report through `call_from_thread`, a few event-loop turns later.
  Tests wait for the state they expect (`until` in `test_spotify_tui.py`),
  with a timeout; waiting for `app.workers` alone was flaky.
- **`pilot.pause()` lets the screen's queued messages run**; checking a
  condition does not. After a condition holds, pause once before acting.
- **`Widget.focus()` is applied later** (`call_later`), and a `TabbedContent`
  then switches to the pane that holds the focused widget. Setting `active`
  just after a screen mounts was undone by the screen's own first focus. The
  review screen sets `loaded` at the end of `on_mount`, and tests also wait
  for `app.focused`.
- **A `Button` ignores clicks for 0.2 s after a press** (its `-active` effect).
  A test that clicks it twice must wait for the class to go; a person never
  clicks that fast.
- **A `RichLog` holds what is written until it has a size**, so lines written
  while its tab is hidden appear once the tab is shown.
- **Keep the layout still when a message appears**: an empty status line
  sized `auto` grew the dialog, which is centred, so the buttons moved.
  `#picker-status` and `#write-status` have a fixed height.
- **Nothing may print while the app runs.** `run_tui` swaps the root
  logger's handlers for one that feeds the Log tab, and puts them back after.
- Pass `markup=False` to `OptionList`, and put table cells and labels in
  `rich.text.Text`: show and episode names can hold `[` and `]`.
- Headless screenshots: `app.save_screenshot()` writes an SVG; on macOS
  `qlmanage -t -s 1400 -o <dir> <file>.svg` turns it into a PNG to look at.

- **A skip must not hold its own end**: a place exactly at the end of a range that counted as
  inside would be skipped to again, for ever. Breaking the rule on purpose showed that no
  case held it.
- **ExoPlayer delivers a message at the place a seek lands on too**, not only when playing
  gets there. To leave a chapter alone that the listener tapped, remember what was asked for.

## Checking a claim

- **Read the state before the step that is under test.** A check of "the speed
  survives a restart" had never set the speed: the script missed the dialog's Done.
  Printing the value before the restart, too, is what showed it.
- **A filter that hides an error reads as success.** `gradlew … | grep "^e:"` printed nothing
  because Gradle had refused to start (the default Java is 8; `scripts/android.sh` finds 21),
  and a failed `swiftc` left the program from before to be run again. Print the exit code, and
  delete what a build is to replace.
- **`check > log; tail log` exits with `tail`'s code.** A failed `scripts/android.sh check`
  was reported as "exit code 0" that way. Keep the check's own code
  (`check > log; r=$?; tail log; exit $r`), and read the last lines.
- **Green tests are not a green check.** Android lint runs only with
  `scripts/android.sh check`, and found an error that five units of tested work had
  carried along. Run it for each unit that touches a screen.
- **A CI run "cancelled" after 15 minutes without a step** never got a runner; it says
  nothing about the code (`gh run view <id> --json jobs` shows no steps).
- **The log of a failed run names the test; what it saw is in the run's artifacts**, for seven days
  (`gh api repos/digster/sonic/actions/runs/<id>/artifacts`). Android's JUnit XML has the assertion's
  message. An `.xcresult` can be read without a Mac: the files in its `Data/` are compressed with
  zstd, and hold the failed case's argument and the app's own log, with times.

## Scripts (`scripts/`)

- **macOS's bash is 3.2.** No associative arrays or `${var,,}`; with
  `set -u`, an empty array must be expanded as `${a[@]+"${a[@]}"}`. Test the
  scripts with `/bin/bash`, and lint with shellcheck
  (`uvx --from shellcheck-py shellcheck -x scripts/*.sh` needs no install).
- A lookup can depend on another: `install` looked for adb before anything had
  found the SDK, and failed where `doctor` (which finds the SDK first) passed.
  Run each command on its own, not just `doctor`.
- `--dry-run` must also keep the messages honest: "installed" is printed only
  after a real install.

## The plan's mockups

- The phone mockups are flex columns that clip: a row with `overflow: hidden`
  (the Continue listening cards) shrinks to nothing when the content below
  grows. `.mk-body > .mk-cards { flex: none; }` keeps it whole, and the list
  runs on under the mini player as a scrolled screen would.
- The Home list appears seven times (the main mockup and six palettes): change
  one block and replace all seven, checking the count.
- The built-in browser's reload can show the earlier copy of a local file;
  navigate to it again to see a change.

## Cloud sessions

- **Maven Central rate-limits the container's shared address (HTTP 429)**,
  for Gradle and for Robolectric's own jar downloads. Do not change the
  project's repositories; add a container-only init script that prefers
  Google's mirror, `https://maven-central.storage-download.googleapis.com/maven2/`,
  at `~/.gradle/init.d/maven-central-mirror.gradle.kts`, and pass
  `robolectric.dependency.repo.url` to test tasks from the same script.
- The Android SDK is not preinstalled. Install the command-line tools into
  `/opt/android-sdk`, accept licences, then `platforms;android-37.2`,
  `build-tools;37.0.0` and `platform-tools`; export `ANDROID_HOME`.
- `curl` the Gradle `.sha256` file with `-L`: the URL redirects, and without
  `-L` the "checksum" is an HTML page. Gradle's wrapper then (rightly) refuses
  the distribution.
- **A cloud session cannot delete a branch on GitHub.** `git push origin --delete` says "Everything
  up-to-date" and does nothing, and the API refuses. Look with `git ls-remote --heads origin`.
- `uv init` writes Claude as the package author. Replace it: the owner is
  `digster`.
