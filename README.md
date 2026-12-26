# Sonic

A personal, ad-free podcast player for Mac and Android, with iOS and web
planned. No account, no server, no tracking.

Subscriptions, saved episodes, bookmarks, listening progress and history, and playlists
sync between devices
through a private folder in the owner's Google Drive, which both apps read and
write. Nothing is published, and each app also works on its own. Everything
else (episodes, downloads) stays on each device in its platform's own storage.

## Status

Phase 0 (foundations) is under way; see the roadmap in the plan.

| Phase 0 item | State |
| --- | --- |
| Drive file contract: schemas, fixtures, merge rules | Done: [schema/](schema/README.md) |
| Spotify import (followed shows and saved episodes) | Done: `sonic-tools spotify-import`, a terminal app that lets you review every match |
| Android project scaffold | Done: [apps/android](apps/android) |
| CI for the contract, tools, Android and the Mac | Done: [.github/workflows](.github/workflows); the Mac's runs on GitHub's `xcode-27` image |
| Feed corpus for the parsers | Done: [fixtures/feeds](fixtures/feeds/README.md), synthetic cases plus a live check of 37 real feeds |
| Mac project scaffold | Done: [apps/apple](apps/apple): the Xcode project and the SonicKit package, whose Drive file rules and feed reader in Swift pass every shared fixture, the corpus and all 37 real feeds |
| Build and install scripts | Done: [scripts/](scripts) `android.sh` and `mac.sh` |
| Drive sign-in check on both devices | Both apps are connected to the real Drive and sync with each other (22 December 2026; [steps below](#connecting-google-drive)). Left to see: whether sign-in still holds after 7 days |
| Confirm the open decisions in the plan | Waiting for the owner |

Phase 3 (power listening) has started, on both apps:

| Phase 3 piece | Android | Mac |
| --- | --- | --- |
| A show's own settings, synced: speed, skipping its intro and outro, downloads, notifications | Done | Done, but for notifications, which the Mac app has none of |
| Chapters a show always skips ("Sponsors"), synced | Done: on every chapter, and in the show's settings | Done: the same |
| Folders for shows, synced | Done: tiles in Library | Done: groups in the sidebar |
| Listening history, by day | Done: the clock on Home | Done: History in the sidebar |
| Bookmarks with notes, synced, and exported as Markdown | Done: the pin in the player | Done: the pin in the player bar, ⌘B |
| Transcripts from the feed, which follow the episode, with search and tap-to-seek | Done: in the player and on the episode's page | Done: in the player bar and on the episode's page |
| Trim silence and voice boost | Done: with the speed in the player, and in Settings | Done: in the speed menu and in Settings; trim silence for downloaded episodes |
| Searching what is in the library | Done: Library, a show's episodes, a playlist | Done: the sidebar's shows and playlists, a show's episodes, a playlist |
| Sorting shows and playlists: recents, recently added, recently updated, alphabetical | Done: Library | Done: the sidebar |
| Who is behind a show or in an episode, ways to support it, and the shows it recommends, from the feed | Done: on both pages | Done: the same |
| Spotlight: followed shows and their episodes by title; a result opens its page | The Mac's | Done |
| Themes: six palettes beside the system's own colours, true black in dark mode, compact lists | Done: Settings, Appearance | Done: the same |
| Listening stats: time by week, month and year, and by show | Done: from History | Done: Stats in History |
| Sharing an episode, or a moment in it | Done: the player and every episode's menu | Done: the same |
| Searching the episodes of every show, with filters, bookmarks' notes, transcripts and recent searches | Done: the Search tab | Done: the toolbar's search |

Phase 5 (stretch) has started. The Mac listens to an episode, and both apps use what it makes:

| Phase 5 piece | Android | Mac |
| --- | --- | --- |
| Transcripts of episodes whose publisher gives none | Reads the Mac's, through Drive | Done: made on the Mac |
| Summaries, and chapters where the publisher gives none | Shows the Mac's | Done: made on the Mac |
| Ads marked in the player, and skipped if you like | Done: in audio as long as the Mac's copy | Done |
| Video podcasts | Not planned for now | Not planned for now |

Phase 2 (the Mac app) is built:

| Phase 2 piece | State |
| --- | --- |
| Library in SwiftData with the phone's change times and removal markers (`SonicLibrary`) | Done |
| Follow by address, unfollow, refresh, OPML import and export; refresh interval, Refresh (⌘R) | Done |
| Home (grouped by show), the shows in the sidebar, Show and Episode pages, Settings | Done |
| Search (directory, pasted Spotify or Apple links), with a preview of a show before following it | Done |
| Spotify import inside the app: sign-in in the browser, every show's feed found and open to review, then follows and a playlist (`SonicSpotify`) | Done; run on the owner's Spotify library (22 December 2026) |
| Saving an episode saves it on Spotify too, in Your Episodes, and following a show follows it there; what the phone saves and follows goes through the Mac (`SonicSpotify`) | Done; not yet tried on a real Spotify library |
| Drive sync: sign-in in the browser, first merge, sync on opening, after changes and on quitting, status in Settings (`SonicDrive`, `SonicLibrary/Sync`) | Done; connected to the real Drive |
| Liquid Glass: the player floats over the page, the bars above and below it have no background of their own, and the window lets through what is behind it, as much as Settings, Appearance says | Done |
| Playback: player bar, Now Playing, media keys and AirPods, chapters, speed, sleep timer, progress and history | Done |
| Playing on Google Home speakers, speaker groups and TVs, and taking over what the phone plays there (`SonicCast`) | Done; played on a Google Nest Mini, and an episode taken over there from the phone app; the owner plays on speakers with the installed app |
| Up Next and the menu-bar mini player | Done |
| Downloads: by hand and automatic, removed once played | Done |
| Saved episodes and playlists, with playlist-file import | Done |

Phase 1 (the Android app) is built:

| Phase 1 piece | State |
| --- | --- |
| Drive file rules in Kotlin (`:core:sync`) | Done: passes every shared fixture |
| Feed reader in Kotlin (`:core:feed`) | Done: passes the corpus and matches the reference on all 37 real feeds |
| Local database with change times and removal markers (`:core:data`) | Done |
| Follow by address, unfollow, refresh, OPML import and export | Done |
| Search (directory, pasted Apple Podcasts, Spotify and feed links), with a preview of a show before following it (`:core:directory`, `ui/search`) | Done; checked on an Android 16 emulator, not yet on the phone |
| Home, Library and Show screens | Done. Home groups "New from your shows" (the last 30 days) by show |
| Playback service, Player screen and mini player | Done: background audio, lock-screen and notification controls, resume, speed, sleep timer |
| Casting to Google Home speakers, speaker groups and TVs | Done; played on a Google Nest Mini |
| Listening history and progress recorded from the first build | Done |
| Up Next: play next or last, reorder, continuous play | Done |
| Manual playlists, with playlist-file import (the Spotify import's included) | Done |
| Downloads: by hand or automatic, Wi-Fi only, removed once played; Downloads tab; Settings | Done |
| Episode screen with show notes (links, tappable timestamps); saved episodes | Done |
| Chapters (from the feed's chapters file or the audio file), configurable skips, sleep to the end of a chapter | Done |
| Background refresh with an interval setting, refresh on opening, new-episode notifications | Done |
| Battery step: Keep Sonic awake, and Samsung's Never sleeping apps | Done |
| Onboarding: bring shows in (or connect Drive), then notifications and background activity | Done |
| Drive sync: connect, merge, upload, sync status in Settings (`:core:drive`, `core/data/sync`, `app/sync`) | Done; syncs with the Mac through the real Drive |
| Signed release build installed with `adb install -r` | Done on the S22 Ultra (19 Dec 2026): the first-run checklist passed; the three faults it found are fixed, and version 0.1.1 passed their check on the phone ([HANDOFF.md](HANDOFF.md#results-of-the-device-runs)) |

## Documents

| File | Contents |
| --- | --- |
| [docs/plan.html](docs/plan.html) | The build plan in one document: requirements, open decisions, architecture, Google Drive sync design, feature scope, mockups of the phone and Mac screens with the design rules, colour themes and design options, roadmap, testing approach, risks, and the feature comparison of the leading podcast apps |
| [docs/casting-from-the-mac.md](docs/casting-from-the-mac.md) | How the Mac plays on Google Home speakers: the protocol, what macOS asks for, what was decided, what a real speaker taught, and what is still to be tried |
| [schema/README.md](schema/README.md) | The Drive file contract both apps implement: formats, reading checks, canonical form, merge rules, fixtures |
| [fixtures/feeds/README.md](fixtures/feeds/README.md) | How both apps must read a feed: the rules, the synthetic cases, the survey of real feeds, the live check |
| [fixtures/directory/README.md](fixtures/directory/README.md) | How search reads the directory's answers, pasted links and Spotify pages: the rules and their cases |
| [fixtures/spotify-import/README.md](fixtures/spotify-import/README.md) | How the Spotify import reads a Spotify library and matches it to feeds: the rules and their cases |
| [fixtures/library-search/README.md](fixtures/library-search/README.md) | How both apps match what is typed against shows, episodes and playlists they already have |
| [fixtures/library-sort/README.md](fixtures/library-sort/README.md) | The order shows and playlists are listed in: recents, recently added, recently updated, alphabetical |
| [fixtures/episode-search/README.md](fixtures/episode-search/README.md) | Searching the episodes of every show: what is found, in which order, the filters, moments, and recent searches |
| [fixtures/show-skips/README.md](fixtures/show-skips/README.md) | What a show's intro and outro skips do to an episode |
| [fixtures/chapter-skips/README.md](fixtures/chapter-skips/README.md) | Which chapters a show's skip words mean, and what is skipped |
| [fixtures/show-folders/README.md](fixtures/show-folders/README.md) | How a folder for shows is named, and when two names are one folder |
| [fixtures/listening-days/README.md](fixtures/listening-days/README.md) | How listening history is put into days |
| [fixtures/listening-stats/README.md](fixtures/listening-stats/README.md) | How the listening stats are added up |
| [fixtures/bookmarks/README.md](fixtures/bookmarks/README.md) | The order bookmarks are listed in, and what their Markdown looks like |
| [fixtures/opml-export/README.md](fixtures/opml-export/README.md) | The subscription list both apps export |
| [fixtures/sharing/README.md](fixtures/sharing/README.md) | What sharing an episode, or a moment in it, hands to another app |
| [fixtures/transcripts/README.md](fixtures/transcripts/README.md) | Which transcript of an episode is read, and how the files say who speaks when |
| [fixtures/voice-boost/README.md](fixtures/voice-boost/README.md) | What voice boost does to the sound, and the levels it has to reach |
| [fixtures/digests/README.md](fixtures/digests/README.md) | What an app does with a digest: when its times hold, and how its ads are skipped |
| [fixtures/themes/README.md](fixtures/themes/README.md) | The six colour themes, as both apps must have them |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Architecture of what is built so far, with build and test commands |
| [LEARNINGS.md](LEARNINGS.md) | Pitfalls met while building, so they are not met twice |
| [HANDOFF.md](HANDOFF.md) | Running this branch on your own computer: setup, signing key, phone, install, first-run and Drive checklists, troubleshooting |

The plan is a single self-contained HTML page. GitHub shows its source, so
open the file in a browser to read it. The same file is published as a Claude
artifact, private to the owner, where it can be commented on:
<https://claude.ai/artifact/CktVSVHNHv1xJ8p4ET1DJX>.

## Layout

```
apps/android/    Kotlin / Jetpack Compose app (Gradle)
apps/apple/      Swift / SwiftUI app for macOS, later iOS (Xcode project + SonicKit package)
schema/          The Drive file contract: JSON Schemas, rules, fixtures
fixtures/feeds/  Feed corpus for both parsers: synthetic cases, live-check list
fixtures/directory/  Search's cases: directory answers, pasted links, Spotify pages
fixtures/spotify-import/  The Spotify import's cases: titles, shows, saved episodes, library pages
fixtures/library-search/  Searching the library: what matches what was typed
fixtures/library-sort/  Sorting the library: recents, recently added, recently updated, alphabetical
fixtures/episode-search/  Searching every show's episodes, filters, moments, recent searches
fixtures/show-skips/  Skipping a show's intro and outro
fixtures/themes/  The six colour themes
tools/           uv-managed Python: contract reference implementation, Spotify import
scripts/         android.sh and mac.sh: build, install and check each app
docs/            The build plan
```

## Tools

Python 3.13 and [uv](https://docs.astral.sh/uv/) are needed. From `tools/`:

```bash
uv sync
```

```bash
uv run pytest
```

```bash
uv run sonic-tools validate --canonical path/to/subscriptions.json
```

Other subcommands: `format` (rewrite a Drive file in canonical form), `merge`
(merge two files as the apps do), `podcast-id` (the id Sonic gives a feed),
`feeds read` (a feed file in the normalised form the apps must match),
`feeds live` (the live check against real feeds, below) and `spotify-import`.
Add `-v` or `-vv` before the subcommand for more logging.

### Checking real feeds

The committed feed corpus is synthetic. To check the reader against real
feeds, without committing them:

```bash
uv run sonic-tools -v feeds live
```

It downloads the 37 feeds in `fixtures/feeds/live-feeds.json` into
`fixtures/feeds/live/` (ignored by git, about 150 MB) and writes `report.md`
there, listing anything the reader could not use.

### Importing from Spotify

The Mac app has this built in (File, Import from Spotify; see
[Using it](#using-it-1)), and it adds shows and episodes to your library with no
files in between. This is the terminal version, by the same matching rules
([fixtures/spotify-import](fixtures/spotify-import/README.md)); it writes files
that either app can import.

Spotify has no OPML export, so the import reads your library through the
Spotify Web API.

1. Create an app at [developer.spotify.com](https://developer.spotify.com/dashboard)
   (the Personal tier is enough; the app's owner needs Spotify Premium) and add the redirect URI
   `http://127.0.0.1:8888/callback`.
2. Put its client id in `SONIC_SPOTIFY_CLIENT_ID` (see [.env.example](.env.example)).
   No client secret is needed: sign-in uses PKCE.
3. Run, from `tools/`:

```bash
uv run sonic-tools spotify-import --out ~/Downloads/spotify-import
```

In a terminal this opens a review app. **Sign in with Spotify** opens the
browser (the link is also shown, to copy). Sonic then reads the shows you
follow and the episodes you saved, looks for each show's feed in Apple's
podcast directory (about three seconds apart, as Apple asks) and matches the
saved episodes. Then it lists everything for review:

- **Shows** and **Saved episodes** tabs, each with a filter (matched, not
  matched, left out), and a **Log** tab.
- **Space** leaves the selected show or episode out of the files, or puts it
  back.
- **Enter** on a show opens its feed choices: every directory result,
  including ones too far from the name to be taken on their own ("weak
  match"), a new search with other words, a pasted feed address, or no feed.
  Its saved episodes are matched again against the new feed.
- **O** opens the show or episode in Spotify; **W** writes the files, after
  asking for the folder and the playlist's name; **Q** quits without writing.

With `--plain`, or when the output is not a terminal, it takes the best
matches and writes the files straight away, as before; `-v` shows its
progress. Either way the output folder then holds
`subscriptions.opml` (the followed shows that have a public feed),
`spotify-playlist.json` (the saved episodes as one new playlist, named like
"Spotify, 19 Dec 2026") and `report.md` (what matched, and every show or
episode that did not, such as Spotify-only shows). Either app imports the
first two: on Android, in Library's menu (⋮), choose "Import subscriptions
(OPML)", then "Import playlists (file)"; on the Mac, choose File, Import
OPML (⌘O), then File, Import Playlists (⇧⌘O). Running it again makes a new playlist and never overwrites an
earlier output folder. The report lists the shows and episodes you left out,
and says which feeds you picked or pasted. Android has only the file import, and
gets what the Mac imported through Drive.

## Android app

### The short way

`scripts/android.sh` does the steps below and checks what tends to go wrong
first (no JDK 21, no signing key, no phone or an unauthorised one). From the
repository's root:

```bash
scripts/android.sh doctor
```

```bash
scripts/android.sh key
```

```bash
scripts/android.sh install
```

`doctor` lists what it found: JDK, SDK, adb, signing key, phone and the Sonic
version on it. `key` creates the signing key once (it asks for a password and
refuses if a key exists). `install` builds the signed release and installs it
on the connected phone; add `--debug` for the debug build. The other
commands are `check` (formatting, tests, lint and a debug build, as CI runs
them), `build`, `fingerprint` (the key's SHA-1, for Google Cloud) and `log`
(Sonic's log from the phone). `--dry-run` prints the commands instead of
running them, and `--help` lists everything.

### Building by hand

Needs JDK 21 and the Android SDK (`ANDROID_HOME`; compile SDK 37.2: with the
command-line tools, `sdkmanager "platforms;android-37.2" "build-tools;37.0.0" "platform-tools"`).
Gradle must run on JDK 21: the build compiles for Java 21 and does not fetch
a JDK, so a `JAVA_HOME` pointing at another version fails it. On a Mac,
`/usr/libexec/java_home -v 21` prints the one to use. With Android Studio
installed, its SDK is enough: put `sdk.dir=/Users/<you>/Library/Android/sdk`
in `apps/android/local.properties` (git ignores it), and the first build
installs the platform it needs.

Modules:
`:app` (screens, settings, download jobs), `:core:playback` (the playback
service and recorder), `:core:data` (database, feed fetching, the library,
listening state, Up Next, playlists and downloads),
`:core:feed` (the feed reader), `:core:sync` (the Drive file rules),
`:core:drive` (Google Drive's REST API) and `:core:model` (show ids). From
`apps/android/`:

```bash
./gradlew spotlessCheck test lint assembleDebug
```

`./gradlew spotlessApply` fixes formatting.

### Using it

On first launch Sonic opens on two steps. The first brings your shows in:
import the `subscriptions.opml` from the Spotify import (or any podcast
app's OPML export), import the `spotify-playlist.json` of saved episodes,
or follow a show by its address. The second asks for notifications,
background activity and, on a Samsung phone, Never sleeping apps. Both can
be skipped; everything in them is also in Library and Settings.

Library's menu, Export subscriptions (OPML), saves the shows you follow to a file that
other podcast apps can import, with folders as groups. The address of a private feed holds
your own key, so keep the file to yourself if you follow one. Importing it into Sonic
follows the shows again, without the folders.

The Search tab looks through your library as you type: your shows, the episodes of
all of them, and moments (the notes of your bookmarks, and the transcripts you have
opened). The chips choose which of these are listed; under Episodes, more chips narrow
them to unplayed, in progress, played, downloaded or saved ones, or by length. An episode
is found by its title, with words of its show's name if you like ("daily bread"). A
transcript opens at what was found, a bookmark plays from its moment. An empty field
offers your last ten searches. The same filters are beside Episodes on a show's page.

Below what you have, it finds new shows by name in Apple's podcast directory (for the
phone's region), and it reads pasted links: an Apple Podcasts show or episode
link finds that show, a Spotify show or episode link finds it by name (Spotify
shares no feeds; pick the one by the same publisher), and a feed address can
be followed or previewed as it is. Follow works from the results; tapping a
show opens a preview, read from its feed, before anything is stored. The
search stays as it was when you switch tabs.

To search what you already have, pull the list down past its top in Library, on
a show's page or in a playlist, or tap the magnifier in the bar. Library's field
narrows Shows, Saved and Playlists at once, and each tab says how many it found;
a show's searches its episodes by title. Accents, capitals, apostrophes and
hyphens do not matter, and every word has to be there. Pull further to check for
new episodes as before; the cross or Back closes the search.

The line above your shows and your playlists says how they are sorted. Tap it to choose:
Recents (what you listened to last, or have just followed or changed, first), Recently added,
Recently updated (the show with the latest episode first, and the playlist changed last), or
Alphabetical. Choosing the one that is chosen turns it round, as its arrow shows. Folders
are sorted among the shows, by the latest of theirs. What you hear on the Mac counts as well,
once it has synced; the order itself is each device's own. Saved episodes are always listed by
when you saved them.

Sonic checks every show for new episodes in the background (every 5 hours
by default; from every 15 minutes to once a day, or never), when it is
opened (if the last check is over 30 minutes old), and when you pull down on
Home or Library. Settings (Home, gear icon) sets the interval, shows when
the last check ran, and has Check now. New episodes from background checks are notified, one
notification per show; the permission is asked for during the first run
(or, if that was skipped, when you follow your first show). An episode counts as new only if it was published
in the last week.

Android and Samsung both hold back background work to save battery. Once a
show is followed, Home shows a card that asks for whichever the first run
did not get: "Allow" opens
Android's dialog to exempt Sonic from battery optimisation, then, on a
Samsung phone, "Open the list" opens Samsung's Never sleeping apps list,
where you add Sonic with +. (An app cannot add itself there.) The same two
are in Settings: "Keep Sonic awake" and "Never sleeping apps (Samsung)".

Home has "Continue listening" (episodes started and not finished) and "New
from your shows": one row per show with an episode from the last 30 days,
saying how many are unplayed and when the newest came out. Tap a show's row
to open it and see its newest episodes (up to 10, then "All episodes", which
opens the show); tap again to close it. Open shows stay open while Sonic
runs, across tabs.

Tapping an episode anywhere opens its page: Play or Resume, Save, Download,
Play next, and the show notes, whose links open in the browser and whose
timestamps (such as 12:34) play the episode from that moment. The round
button on each row plays it straight away; in a playlist it plays on from there
to the end. Saved episodes are in Library, under Saved.

Episodes with chapters show them in the player ("Chapter 3 of 6, …", a
scrubber cut into chapters, previous and next chapter buttons; tap the
chapter name for the list) and on the episode page. Sonic reads them from
the chapters file a feed names (Podcasting 2.0) or from the audio file
itself (MP3 and M4A). The sleep timer can stop at the end of a chapter.
The button beside a chapter has its like skipped in every episode of the show: choose
the words that mean it ("Sponsor", rather than "Sponsor: Acme"). They are listed in the
show's settings too, and sync. A chapter you tap yourself still plays.
Settings, Appearance chooses the colours: the wallpaper's (as Android's own apps do) or
one of six palettes. True black makes the background black in dark mode, and Compact
lists gives episodes lower rows. The Mac has the same in its Settings, with the system's
own colours in the wallpaper's place. Each device keeps its own choice.

Skip lengths are in Settings, under Playback: back 5 to 60 seconds, forward
10 to 90; the notification and headset buttons follow them.

When an episode cannot be played, the player and the bar above the tabs say why (no
connection, gone from the publisher's server, audio that cannot be played); Try again, or
the play button, goes on from where it stopped.

Downloaded episodes are kept in the app's own folder,
`Android/data/io.github.digster.sonic/files/Podcasts`: no storage permission
is needed, and uninstalling the app removes them. Settings has Wi-Fi only
(on by default), automatic downloads of new episodes (off by default) and
removal after playing (on by default).

The pin in the player bookmarks the moment you tapped it, with a note if you
write one. An episode's page lists its bookmarks, and Library's Saved tab has a row
that opens them all: tap one to play from there, the pencil to change its note or
remove it. Export writes every bookmark to a Markdown file where you choose. Notes
are kept as you wrote them, so links and tags for a notes app work there. Bookmarks
sync, and stay when you unfollow their show.

Where a feed names them, a show's page lists the people behind it, an episode's page who
is in it; tap a person for their page. Support the show opens the publisher's own page for
that. A show can also recommend others: "Recommends 8 shows" lists them, each with Follow.

To play on a Google Home speaker, or a TV with Google Cast, tap the button between the speed
and the sleep timer in the player and choose it; speaker groups are in the list too. The
speaker streams the episode from its publisher, and the phone is its remote: the controls, the
notification, the volume keys, Up Next, your place, the skips and the sleep timer work as
always. Trim silence and voice boost are the phone's only, and a speaker plays at up to 2×.
Choose This phone to go on there; if the speaker is lost, the episode waits on the phone.
Phone and speaker have to be on the same Wi-Fi. When the Mac takes the episode over, or plays
its own there, the phone lets the speaker go and keeps your place, paused.

Share, in the player or in an episode's menu, hands an episode to another app as its
name and a link to its page; from the player also with the moment it is at ("12:34"). The
time is in the text, and in the link for sites that can start there. It never shares the
audio's address, which in a private feed holds your own key.

Share a clip… in the player makes an audio file of up to two minutes. It starts with the
half minute you just heard: drag the ends, or move them by a second, Listen, and Share. What
you hear is the file that is sent, with the episode's name and link beside it.

The speed button in the player also has Trim silence, which shortens the pauses
between words, and Voice boost, which brings quiet and loud voices to one level and
takes out rumble. Both are in Settings too, under Playback. They count for every show,
on this phone only.

Many shows publish transcripts. An episode that has one shows it from its page
(Transcript) and from the player (the lines of text). It follows along while the
episode plays; tap a paragraph to play from there, or pull down to search. Scroll away
and it stays where you are, until you tap Back to now. A transcript you have opened is
kept, so it works offline. After updating to a version that has transcripts, they
appear for the episodes you already have with the next check for new episodes.

If you use Sonic on a Mac too, the Mac can listen to an episode for you (see Summaries,
under the Mac app). Its page on the phone then has a summary, with more on a tap, chapters
and a transcript where the publisher gives none, and the player marks the ads on its
scrubber. Skip ad, in the player, goes past the one playing. With Skip ads on, under the speed
button or in Settings, Sonic skips them by itself, and Go back returns to the one it skipped.
Many shows put other ads into every download. When the phone's audio is not as long as the
Mac's was, its ads are elsewhere, and nothing is marked or skipped.

The clock on Home opens your listening history: what you listened to, by day, on
every device that syncs, with how long you spent on each episode. Scroll down for
earlier days. The bars at the top of
that page open the stats: how long you listened in a week, a month, a year or in all, and
which shows it went to. Tap a bar for its day and time; the arrows lead to earlier weeks.

Shows can be kept in folders. New folder, in Library's menu (⋮), asks for a name
and the shows to put in it; Move to folder, in a show's menu, puts that one show in
a folder or takes it out. Library lists folders among the shows. A folder's own menu edits it
(its name and its shows) or removes it, and its shows are then back in the main
list. A folder holds at least one show: when the last one leaves, it is gone.
Folders sync, and a search finds a show whichever folder it is in.

A show can have settings of its own, in its page's menu (⋮, Show settings): its
speed, how much to skip at the start and at the end of each episode (up to 10
minutes), new-episode notifications and automatic downloads. They sync, so they
hold on the Mac too. An episode ends, and counts as played, where the skip at its
end begins; jump past that point and it plays to the real end. The speed you
choose in the player is kept for that show if it has its own, else for every show
that has none.

### Signing and installing on the phone

Every build that reaches the phone must be signed with the same key: Android
only updates an app signed with the key it was installed with, and Google
sign-in for Drive is registered against that key's fingerprint. Create the key
once and keep it, and a backup, outside the repository. `scripts/android.sh key`
does all of this; by hand:

```bash
keytool -genkeypair -v -keystore ~/keys/sonic.jks -alias sonic -keyalg RSA -keysize 4096 -validity 36500
```

Then create `apps/android/keystore.properties` (ignored by git):

```properties
storeFile=/home/you/keys/sonic.jks
storePassword=…
keyAlias=sonic
keyPassword=…
```

With that file present, debug and release builds are both signed with the key.

On the phone (a Samsung Galaxy on Android 16; other phones name things a
little differently):

1. Settings, About phone, Software information: tap **Build number** seven
   times. Developer options appears at the bottom of Settings.
2. Developer options: turn on **USB debugging**.
3. Settings, Security and privacy: turn off **Auto Blocker** while installing.
   It blocks commands over USB, and with it on `adb` sees no phone or the
   install is refused. Turn it back on afterwards; Sonic keeps working.
4. Connect the cable and accept the "Allow USB debugging?" prompt on the
   phone. `adb devices` should then list it as `device`. If the prompt never
   appears and `adb devices` says `unauthorized`, open the USB notification
   and set **Use USB for** to **Transferring files**: on the S22 Ultra the
   prompt only came up after that.

Without a cable, Developer options, **Wireless debugging**, "Pair device with
pairing code" gives an address and code for `adb pair <address>`, then
`adb connect <address shown on the Wireless debugging screen>`.

Build and install from `apps/android/` (or `scripts/android.sh install`):

```bash
./gradlew assembleRelease && adb install -r --user 0 app/build/outputs/apk/release/app-release.apk
```

`--user 0` installs for the phone's main user. Without it, a Samsung phone
with Secure Folder (which is another Android user) refuses with "Shell does
not have permission to access user 150".

The debug build (`assembleDebug`, `app/build/outputs/apk/debug/app-debug.apk`)
is signed with the same key, so either can replace the other and the library
stays; it logs more. To see Sonic's log while you use it:

```bash
adb logcat | grep -E "sonic\.|AndroidRuntime"
```

The application id `io.github.digster.sonic` is fixed: changing it would
orphan the installed app and its Drive sign-in.

### Connecting Google Drive

Drive sync keeps subscriptions, saved episodes, progress, listening history
and playlists in step between devices, through a `Sonic` folder in your own
Google Drive. Sonic asks only for the `drive.file` permission: it sees the
files it creates and nothing else in the Drive. There is no server, and the
Android app holds no client id or secret.

Sonic is not a published app, so it signs in through a free Google Cloud
project of your own, whose audience is External and stays in Testing. Set it
up once, at console.cloud.google.com, signed in with the Google account whose
Drive Sonic should use:

1. Create a project, for example `Sonic`.
2. APIs & Services, Library: turn on the **Google Drive API**.
3. Google Auth Platform: give the app a name (`Sonic`) and your address as
   the support email, and choose the audience **External**.
4. Audience: leave the publishing status at **Testing**, and under **Test
   users** add your own Google address. In Testing, only the listed test
   users can sign in.
5. Data access: add the scope `https://www.googleapis.com/auth/drive.file`.
6. Clients: create one client for each app, both in this project. Drive
   gives `drive.file` access per project, so this is what lets the phone and
   the Mac see the same `Sonic` folder.

**The Android client.** Create client, type **Android**, with the package
name `io.github.digster.sonic` and the SHA-1 fingerprint of your signing key,
which this prints:

```bash
scripts/android.sh fingerprint
```

(By hand: `keytool -list -v -keystore ~/keys/sonic.jks -alias sonic`, the
`SHA1:` line.) Nothing is copied from this client: Google recognises the app
by its package name and signature.

**The Mac client.** Create client, type **Desktop app**, named for example
`Sonic for Mac`. Google then shows a client id and a client secret: copy both
at once, or download the JSON, because the full secret is shown only this
once (a lost one is replaced by adding a new secret to the client). The Mac
app wants the JSON file. Keep it outside the repository, like the Android key
(git ignores `client_secret*.json` in case one lands there). Nothing else is
registered: no bundle id, fingerprint or redirect address. Google deletes a
client that has gone unused for six months, after a warning email.

**On the phone:** build and install with that key (see above), open Settings
(Home, gear icon) and turn on **Drive sync**, or choose **Connect Google
Drive** in the first run.

**On the Mac:** open Settings (⌘,), Google Drive, and press **Connect…**. The
first time, Sonic asks for the client's JSON file; it keeps the id and secret
in the Keychain, so the file is not needed again. Then your browser opens at
Google, and sends you back to Sonic when you are done.

On both, Google asks which account to use, warns that it has not verified the
app (it is your own: continue), and asks whether Sonic may use its own files
in your Drive. Leave that box ticked.

In Testing, Google's documentation says a test user's sign-in expires 7 days
after consent. If it does, sync stops, Settings shows **Sign in again**, and
nothing is lost: signing in finds the same folder. If the weekly sign-in gets
tiresome, Audience, **Publish app** moves the project to In production, which
keeps the sign-in; `drive.file` is a non-sensitive scope, so Google does not
need to verify the app for it. (Google also offers a Personal mode, which only
its creator's account can use and which does not lapse. It is chosen once, on
its own page, when a project is created; an existing project cannot be
switched to it.)

If Settings says Google does not recognise this build, the package name or
the SHA-1 in the Android client does not match the key the app was signed
with; a debug build without `keystore.properties` is signed with the SDK's
debug key, which has a different fingerprint. If it says the Drive API is
turned off, step 2 is missing or still taking effect. If Google refuses your
account, it is missing from the test users (step 4).

Unless it is signed with a certificate (Mac app, "Signing" below), macOS sees every
new build of the Mac app as a new app: after an update it may ask whether Sonic can
use "Sonic: Google Drive" in the Keychain. Choose **Always Allow**.

How sync behaves:

- **When:** on opening the app, before every check for new episodes (pull to
  refresh, Check now and the background check), about 30 seconds after you
  change something (playback pausing included), and with Sync now. Without a
  network it waits and retries. The Mac also syncs when you come back to
  Sonic after more than five minutes, and quitting sends the last changes
  first (for five seconds at most); View, Sync with Google Drive is ⇧⌘R.
- **Picking up where you left off:** an episode paused in the player, on
  either device, moves to the place the other one left it at. One playing is
  left alone.
- **First connect:** an empty folder takes this device's library; a device
  with nothing takes the folder's. When both have a library and the merge would
  add to either, Sonic shows what each side would gain and merges only if
  you agree; when they already match (turning sync off and on again, say), it
  just connects. Nothing is removed on a first connect.
- **Merging** is per record: the newest change wins, and an unfollow or
  unsave on one device reaches the other. Listening history only grows.
- **What it asks you:** if Drive's list would unfollow every show on the
  device, Settings asks whether to unfollow them or keep them; if a file in
  Drive cannot be read, it offers to replace it with the device's copy; a file
  from a newer Sonic is left alone until you update. Home says so when sync
  needs you.
- **Turning it off** stops syncing on that device and forgets its own sign-in.
  Your library stays there and in Drive, and the other device stays connected.
  Turning it on again on the phone asks which account to use. Google keeps the
  permission itself: to withdraw it, for every device at once, remove Sonic at
  myaccount.google.com/connections. Deleting the `Sonic` folder in
  Drive also stops sync; connecting again starts a new folder.

## Mac app

The Xcode project and the SonicKit Swift package, which holds the Drive file
rules (`SonicSync`), the feed reader (`SonicFeed`), the library
(`SonicLibrary`: SwiftData, following, refreshing, OPML, Up Next, history,
Drive sync),
search (`SonicDirectory`: the podcast directory, pasted links, Spotify pages),
playback (`SonicPlayback`: the player, Now Playing, chapters, the sleep timer),
Google Drive (`SonicDrive`: its REST API and signing in to Google),
the Spotify import (`SonicSpotify`), signing in through the browser
(`SonicSignIn`), Google Cast speakers (`SonicCast`)
and the shared value types and loggers (`SonicModel`). The window finds and
follows shows, lists their episodes, plays, saves and downloads them, keeps
playlists, syncs with the phone, and brings a Spotify library over.

Needs Xcode 27 on macOS 27 (the app targets the macOS in use). No Apple
developer account is needed: the app is signed to run on this Mac only.

### Signing

macOS remembers what you allowed an app by its signature, and an app that is signed to
run on this Mac only gets a new one with every build. To play on speakers Sonic needs
the permission for the local network, so sign it with an Apple Development certificate,
which is free with an Apple account (Xcode makes one: Settings, Apple Accounts, Manage
Certificates). Once is enough:

```bash
scripts/mac.sh sign
```

It writes `apps/apple/Signing.local.xcconfig`, which git ignores. After the next install
macOS asks once more about the Keychain (Always Allow), and about the local network when
you first open the list of speakers.

### The short way

From the repository's root:

```bash
scripts/mac.sh run
```

```bash
scripts/mac.sh install
```

`run` builds the Debug app and opens it. `install` builds the Release app and
copies it to /Applications, after asking a running Sonic to quit; it only
ever replaces a Sonic there, and `--to ~/Applications` installs elsewhere.
The other commands are `doctor`, `sign`, `check` (the checks CI runs), `build`
(Release, or `--debug`; prints where the app is), `log` and `xcode` (opens the
project). `--dry-run` prints the commands instead of running them.

### Building by hand

In Xcode: open the project, pick the **Sonic** scheme and **My Mac**, then
Product, Run (⌘R). From `apps/apple/`:

```bash
open Sonic.xcodeproj
```

On the command line, also from `apps/apple/`:

```bash
xcodebuild build -project Sonic.xcodeproj -scheme Sonic -configuration Release -destination 'platform=macOS' -derivedDataPath build/DerivedData.noindex
```

```bash
open build/DerivedData.noindex/Build/Products/Release/Sonic.app
```

The built app stays in `build/`, which git ignores; drag it to Applications
to keep it, or use `scripts/mac.sh install`.

### Using it

- **Find an episode:** type in the toolbar's search field (Edit, Search, ⌘F). As you
  type it looks through your shows, the episodes of all of them, and moments: the notes
  of your bookmarks, and the transcripts you have opened. The bar above the results
  chooses which of these are listed, and under Episodes a Filter menu narrows them
  (unplayed, in progress, played, downloaded, saved, length). An episode is found by its
  title, with words of its show's name if you like ("daily bread"). A transcript opens at
  what was found; a bookmark plays from its moment. While the field is empty it offers
  your last ten searches.
- **Find a new show:** the same results end with shows from Apple's podcast directory
  for your Mac's region; Follow adds a show without leaving the results, and clicking a show
  opens a preview with its description and every episode, read from its feed,
  before you follow it.
- **Paste a link** into the same field: an Apple Podcasts show or episode link
  finds the show; a Spotify show or episode link finds it by name, since
  Spotify shares no feeds (pick the one by the same publisher); a feed address
  can be followed or previewed as it is. Spotify's short `spotify.link` links
  need opening in a browser first.
- **Follow a show by its feed:** File, Follow a Show (⌘N), or **+** in the
  toolbar, and paste its feed address (`feed://`, `itpc://` and addresses
  without `https://` work too). The show's page opens.
- **Come over from Spotify:** File, Import from Spotify (⌥⌘O). The first time it
  asks for the client ID of a Spotify app of your own, and shows how to make one
  (its owner needs Spotify Premium; the same one serves `sonic-tools`). Then:
  1. Choose what to bring over, and sign in to Spotify in your browser. Sonic
     asks only to read your library, and keeps no sign-in afterwards.
  2. Review. Sonic looks for each show in Apple's directory, which allows about
     20 searches a minute, so a long list takes a few minutes; you can review
     meanwhile. **Needs a Look** shows what was not found, or was found under
     another name. For any show, pick another result, search again, paste a feed
     address or an Apple Podcasts link, or choose None of these. Untick a show
     or an episode to leave it out (Space ticks the selected show).
  3. Import follows the shows and puts the saved episodes in one new playlist,
     named like "Spotify, 22 Dec 2026". The last page lists everything that
     stayed behind, with links to it on Spotify; Copy What Stayed Behind takes
     the list along.

  The import changes nothing on Spotify. Importing again makes another playlist. Shows that
  are only on Spotify have no feed, so no podcast app can follow them. Settings,
  Spotify changes the client ID.
- **Import a subscription list:** File, Import OPML (⌘O), for the file
  `sonic-tools spotify-import` writes or another podcast app exports.
- **Export your shows:** File, Export OPML (⇧⌘E), as a backup or for another podcast app.
  Folders are kept as groups. The address of a private feed holds your own key, so keep the
  file to yourself if you follow one. Importing it follows the shows again, without the folders.
- **New episodes:** Sonic checks when it opens (if the last check is over half
  an hour old), at the interval in Settings (⌘,; every 5 hours unless
  changed), and with View, Refresh (⌘R). Home lists what is in progress, then
  each show with new episodes from the last 30 days: click a show to open its
  group. The Home badge counts unplayed new episodes. When a show could not be checked,
  Settings, General says so: click Problems for which, and why, with Try Again and Open Show.
- **A show:** pick it in the sidebar. Its page has every episode Sonic has
  seen, Check for New Episodes and Unfollow; right-click it in the sidebar for
  the same. Go, Back (⌘[) returns from an episode's page.
- **People, support and recommendations:** where a feed names them, a show's page and an
  episode's list who is behind them (click a person for their page) and have Support the
  Show, which opens the publisher's own page. Recommends 8 Shows lists the shows that this
  one recommends, each with Follow.
- **Search your library:** the field at the top of the sidebar (Edit, Search Your
  Library, ⌥⌘F) narrows it to the playlists and shows that match, by name or by
  who makes the show. Return opens the first; Find New Shows looks for the same
  words in the podcast directory. Accents, capitals, apostrophes and hyphens do
  not matter. A show's page and a playlist's have a field of their own beside their
  heading, and a show's has the Filter menu too.
- **Sort your library:** the control above the playlists in the sidebar sorts them and the
  shows: Recents (what you listened to last, or have just followed or changed, first), Recently
  Added, Recently Updated (the show with the latest episode first, and the playlist changed
  last) or Alphabetical, each either way round. Folders are sorted among the shows, by the
  latest of theirs. What you hear on the phone counts as well, once it has synced; the order itself is
  this Mac's own.
- **Trim silence and voice boost:** in the player's speed menu, the Controls menu and
  Settings. Trim silence shortens the pauses between words in episodes you have
  downloaded (a stream plays as it is); on a playing episode it starts at the next
  pause. Voice boost brings quiet and loud voices to one level and takes out rumble, in
  streams too. Both count for every show, on this Mac only.
- **Bookmarks:** the pin in the player bar, or ⌘B, marks the moment that is playing;
  write a note, or just press Return (⌥Return starts another line). The Bookmarks
  place (⌘6) lists them by episode, and an episode's page lists its own: click a time
  to play from there, the pencil to change the note or remove it. Its Export menu
  saves or copies them all as Markdown. They sync with the phone.
- **Transcripts:** an episode whose publisher has one has Transcript in its menu, and
  a button for it in the player bar. It follows along while the episode plays; click a
  paragraph to play from there. The field at the top searches it, and the toolbar's
  button copies it. Scroll away and it stays where you are, until you click Back to Now.
- **Summaries:** Summarize, on an episode's page or in its context menu, has the Mac listen to
  the episode: an hour takes a minute or two. The page then has a summary with what is worth
  knowing, chapters if the publisher gives none, and a transcript likewise. It is made on your
  Mac by macOS's own models, and sometimes wrong. A summary needs Apple Intelligence; without it
  there is a transcript only. The episode's menu makes it again or removes it. Settings,
  Summaries, Summarize downloads does it for every episode you download. All of it syncs, so the phone has
  it too.
- **Ads:** a summary also finds the ads. They are marked in orange under the player's scrubber,
  with Skip Ad while one plays. With Skip Ads on (the speed menu, the Controls menu or Settings)
  Sonic skips them by itself, and offers the way back for some seconds. A place you go to
  yourself plays, inside an ad too. Many shows put other ads into every download: when the audio
  playing is not as long as the one the Mac listened to, nothing is marked or skipped.
- **History:** the History place (⌘5) lists what you listened to, by day, on this
  Mac and on the phone, with how long you spent on each episode. Show Earlier, at
  the end of the list, goes further back. **Stats**, at the top, adds it all up: how
  long you listened in a week, a month, a year or in all, as bars (point at one for its
  day and time) and by show, with the arrows leading to earlier weeks.
- **Folders:** File, New Folder (⌥⌘N) asks for a name and the shows to put in it;
  Move to Folder, in a show's menus, puts that one show in a folder or takes it
  out. Click a folder in the sidebar to open or close it; its context menu edits it
  (its name and its shows) or removes it, which only puts its shows back in the
  main list. A folder without shows is gone. Folders sync with the phone.
- **A show's own settings:** Settings… on its page, or Show Settings… in its
  context menu: a speed of its own, seconds to skip at the start and at the end of
  each episode, and what to download. They sync with the phone. An episode ends,
  and counts as played, where the skip at its end begins; jump past that point and
  it plays to the real end.
- **Play an episode:** the round button at the end of its row, or Play on its
  page. The player floats as a bar of glass over the end of the page (in two rows, without
  the volume, when the window is narrow). It has skip back and
  forward (the lengths in Settings), play and pause, the scrubber with the
  time played, the chapter and the time left, and menus for chapters, speed
  (0.5× to 3×) and the sleep timer (minutes, the end of the episode or of the
  chapter). An episode resumes where it stopped; a show's own speed wins over the
  last one chosen, and changing the speed while such a show plays changes the show's.
- **Transparency:** Settings, Appearance has a slider from Solid to Clear for how much of what
  is behind the window shows through it, blurred. Text stays readable at Clear too. The window
  is solid with true black in dark mode, and while macOS's Reduce Transparency is on.
- **Titles and names are links:** in every list, and in the player bar, a click on an
  episode's title opens its page, with the description, and one on a show's name opens the
  show's. They are underlined while the pointer is on them. The name of a show you don't
  follow opens the page that search would show for it.
- **Volume:** the slider at the end of the player bar, and in the menu-bar player; ⌘↑ and
  ⌘↓ go a step, ⇧⌘↓ or the icon mutes. It is Sonic's own, on top of the Mac's, and is kept.
  While a speaker plays it is that speaker's volume, for everyone who plays there.
- **Speakers:** the button between the speed and the sleep timer (⌘K) lists the Google
  Home speakers, speaker groups and Cast TVs in the house, with what each is busy with.
  Choose one and the episode goes on there from the same place; This Mac brings it back.
  While an episode is paused, what the speaker plays goes on until you press Play.
  Chapters, skips, Up Next, the sleep timer, the media
  keys and your place work as always; trim silence and voice boost are the Mac's only, and
  a speaker plays at up to 2×.
  - **Taking over:** when nothing plays on the Mac and you choose a speaker that plays an
    episode from the phone, the Mac shows that episode and controls it from there on. The
    sound does not stop, and the phone lets go.
  - **Quitting Sonic, or the Mac asleep:** the speaker plays the episode to its end.
    Meanwhile there are no skips, no sleep timer and no Up Next. On waking, or when Sonic
    opens, it asks the speaker how far it is. If the episode is over by then, your place
    is where the Mac last heard of it.
  - A speaker that is lost, or that something else plays on, leaves the episode waiting
    on the Mac, paused.
- **The keyboard and the system's controls:** Space plays and pauses (except
  while typing); the Controls menu has skip back and forward (⌘← and ⌘→),
  previous and next chapter (⇧⌘← and ⇧⌘→), faster and slower (⌥⌘↑ and ⌥⌘↓),
  the sleep timer and Play Next in Up Next (⌥⌘→). The media keys, AirPods and
  Control Center's Now Playing work too: next and previous track skip
  forward and back, as in Apple Podcasts. Go, Current Episode (⌘L) opens the
  page of what is playing.
- **An episode's actions:** its page has Play, Save and Download as buttons, and everything else
  in the menu (…) after them. A right-click on an episode in any list has them all.
- **Up Next:** right-click any episode for Play Next or Play Last. The Up Next
  place in the sidebar (⌘2) lists them in order: drag to reorder, Delete or
  the context menu to remove, Clear to empty it. When an episode ends, the
  first one in Up Next plays. Up Next stays on this Mac.
- **Saved:** Save on an episode's page or in its context menu keeps it in the
  Saved place (⌘3), newest first. Saved episodes stay when you unfollow their
  show, and still play.
- **Save and follow on Spotify too:** turn on Settings, Spotify, Save and follow on Spotify too,
  and agree on Spotify's page in your browser. It uses the client ID of the import above. From
  then on an episode you save also goes to Your Episodes on Spotify, and a show you follow is
  followed there: also those from the phone, once it has synced to this Mac, from an OPML file,
  and from when you were offline, once you are online. What was saved and followed before
  stays as it is, and nothing is ever removed on Spotify. Sonic looks for an episode by its
  title, date and show, and for a show by its name and its newest episodes, since other shows
  can have the name. Settings names what it did not find, and it looks again once a day for a
  week, as Spotify can be hours behind a feed. Every six months Spotify wants you to sign in
  again, which Settings says.
- **Playlists:** File, New Playlist (⇧⌘N), or **+** beside Playlists in the
  sidebar. Fill it with Add to Playlist, on an episode's page or in its context
  menu, which can also start a new playlist with that episode. A playlist's
  page plays from the top (Play All) or from any episode (its round button, a
  double click or Return) to the end: the rest go to the front of Up Next. A click
  on a row selects it. Save All keeps every episode in Saved,
  in the playlist's order; with rows selected (⌘-click, ⇧-click) it saves those,
  and so does the context menu. A bookmark marks the rows already saved. Drag
  to reorder; Delete or the context menu removes. Rename and Delete Playlist
  are in the page's toolbar menu and the playlist's context menu.
- **Import a playlist file:** File, Import Playlists (⇧⌘O), for the
  `spotify-playlist.json` that `sonic-tools spotify-import` writes. Importing
  it again changes nothing. Its episodes play even if you don't follow their
  shows; an episode's page offers to follow, for the artwork and show notes.
- **Chapters and timestamps:** an episode's page lists its chapters (the
  publisher's chapters file, else the ones inside the audio); click one to
  play from there. The button beside a chapter has its like skipped in every episode of
  the show, by the words you choose ("Sponsor"); the show's settings list them, and they
  sync. A chapter you click yourself still plays. Timestamps in the show notes (12:34, 1:02:03) play from
  that moment.
- **Share an episode:** the menu on its page, its context menu, or the player
  bar, which also offers the moment it is at. What is shared is its name and a link to its
  page, never the audio's address (in a private feed that holds your own key).
- **Share a clip:** Share a Clip… in the player bar's share button makes an audio file of up
  to two minutes, starting with the half minute you just heard. Drag the ends or step them by
  a second, Listen, then Share or Save. An episode that is not downloaded is fetched first,
  and let go again afterwards.
- **Mark as played or unplayed:** in the menu on the episode's page, or its context menu.
- **Downloads:** Download on an episode's page or in its context menu keeps
  it on this Mac; it then plays from the file, offline too. The Downloads
  place (⌘4) shows them with their progress, why one failed (Try Again), and
  Show in Finder. Settings, General can fetch new episodes after each check
  (the newest of each show, or all from the last week) and removes a
  download once its episode has been played (on unless changed). A show's
  own choice, in its settings, wins over these.
- **Spotlight:** ⌘Space finds the shows you follow and their episodes, by title or by the
  show's name; Return opens the page in Sonic. The index stays on this Mac. To leave Sonic
  out of Spotlight, turn it off in System Settings, Spotlight.
- **Appearance:** Settings, Appearance has six palettes beside the system's colours, true
  black for dark mode, and compact lists.
- **Sync with your phone:** Settings, Google Drive, Connect…; see
  [Connecting Google Drive](#connecting-google-drive) for the setup and how it
  behaves.
- **The menu-bar player:** the headphones in the menu bar (a waveform while
  playing) open a small player with the same controls, what is up next, and
  Open Sonic. Settings, Playback turns it off. Quitting Sonic first saves
  where the episode was and sends it to Drive; it comes back, paused, the next
  time Sonic opens.

The library lives in `~/Library/Containers/io.github.digster.sonic/Data/Library/Application Support/Sonic.store`
(the app is sandboxed), downloads in `Application Support/Downloads` beside it;
artwork is cached in the container's `Library/Caches/Artwork`. Sync's copies of
Drive's files are in `Application Support/drive-sync`; the Google client and
sign-in are one Keychain item, "Sonic: Google Drive".

### Checks

The command-line checks, as CI runs them (or `scripts/mac.sh check`):

```bash
swift format lint --strict --recursive SonicKit/Package.swift SonicKit/Sources SonicKit/Tests Sonic SonicTests
```

```bash
cd SonicKit && swift test -Xswiftc -warnings-as-errors
```

```bash
xcodebuild test -project Sonic.xcodeproj -scheme Sonic -destination 'platform=macOS'
```

`swift format format --in-place --recursive …` (same paths) fixes formatting.
SonicKit's tests read the fixtures in `schema/` and `fixtures/feeds/` in
place; once the live check has filled `fixtures/feeds/live/`, they also
compare the Swift reader with the reference on every real feed.

Sonic logs to the unified log under the subsystem `io.github.digster.sonic`,
with the Android app's categories (`sonic.app`, `sonic.sync`, `sonic.feed`,
`sonic.player`, `sonic.downloads`, `sonic.drive`, `sonic.db`) and `sonic.spotify`.
Watch it in Console or with:

```bash
log stream --level debug --predicate 'subsystem == "io.github.digster.sonic"'
```

## License

[MIT](LICENSE)
