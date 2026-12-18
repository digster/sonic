# Sonic — feature list

_Last updated: 2026-12-18. Companion to [PLAN.md](PLAN.md)._

This is the feature set Sonic aims for, derived from the leading podcast apps.
"Intersection" is read in two layers:

1. **Core** — features that essentially every top app has. These are table
   stakes and make up the MVP.
2. **Best-of** — the one or two things each app is loved for. These are adopted
   selectively after the MVP.

Anything that needs a backend, an account system, or ad tech is left out on
purpose (see [Excluded](#35-excluded-on-purpose)).

## 1. Apps reviewed

| App | Why it is on the list | What it does best |
| --- | --- | --- |
| Spotify | The app being replaced | Unified home feed, "Your Episodes", device handoff (Connect), auto transcripts, video. 2026 additions: [AI Q&A on episodes](https://techcrunch.com/2026/05/21/spotify-adds-ai-powered-qa-and-briefing-generation-features-to-podcasts/), [prompted playlists for podcasts](https://techcrunch.com/2026/04/07/spotifys-prompted-playlist-feature-will-now-work-for-podcasts-too/), [clip and timestamp sharing](https://www.bgr.com/2183230/spotify-new-feature-share-save-podcast-clips/) |
| Apple Podcasts | Default on Apple devices | Searchable transcripts with tap-to-seek, Enhance Dialogue, 0.5–3x speed, [auto-generated chapters](https://podcasters.apple.com/support/5545-enhance-episodes-with-chapters-links-more), [HLS video](https://www.apple.com/newsroom/2026/02/apple-introduces-a-new-video-podcast-experience-on-apple-podcasts/) (2026) |
| Pocket Casts | Best cross-platform power app | Per-show settings, trim silence, volume boost, folders, bookmarks, stats, [manual and smart playlists](https://podnews.net/update/podcast-casts-playlists) (Jan 2026), [AI chapters](https://blog.pocketcasts.com/2026/07/07/ai-generated-chapters-are-here/) (Jul 2026), open-source clients |
| Overcast | Best audio engine (iOS only) | Smart Speed, Voice Boost, priority-ordered smart playlists, clip sharing |
| AntennaPod | Best open-source app (Android only) | No account, no tracking, inbox, strong Podcasting 2.0 support, OPML |
| Castro | Best queue workflow (iOS only) | Inbox triage: every new episode is queued next, queued last, or archived |
| Snipd | Best "learning" app | Capture a highlight from the headphones, AI summary, export notes to Markdown tools |
| Podcasting 2.0 apps (Fountain, Podverse, TrueFans, Podcast Addict) | Open standards | [Podcast namespace](https://github.com/Podcastindex-org/podcast-namespace) tags: chapters with art and links, transcripts, people, podroll, funding |

## 2. Feature matrix

● = yes, ◐ = partial or paid tier, — = no.
The **Sonic** column says when it lands: **MVP** (phases 1–2), **P3** power
features, **P4** integrations, **P5** stretch, **Later**, or **No**.

The 2026 items are sourced in §1; the rest reflects general knowledge of each
app as of late 2026. Treat it as a prioritisation aid, not a spec — apps change
between releases.

| Feature | Spotify | Apple | Pocket Casts | Overcast | AntennaPod | Sonic |
| --- | :-: | :-: | :-: | :-: | :-: | :-: |
| **Library and discovery** | | | | | | |
| Search and browse a directory | ● | ● | ● | ● | ● | MVP |
| Add any show by RSS URL | — | ● | ● | ● | ● | MVP |
| Private / paid feeds | ◐ | ● | ● | ● | ● | MVP (never synced) |
| OPML import and export | — | — | ● | ● | ● | MVP |
| Folders or tags for shows | — | — | ◐ | — | ● | P3 |
| Per-show settings (speed, skips, downloads, alerts) | ◐ | ◐ | ● | ● | ● | P3 |
| Subscriptions synced across devices | ● | ● | ● | ● | ◐ | MVP (Mac → phone) |
| **Queue and organisation** | | | | | | |
| Up Next queue (play next / last, reorder) | ● | ● | ● | ● | ● | MVP |
| Saved / starred episodes | ● | ● | ● | ● | ● | MVP |
| Auto-remove played downloads | ● | ● | ● | ● | ● | MVP |
| Smart (rule-based) playlists | ◐ | ● | ● | ● | ◐ | P3 |
| Manual playlists | ● | — | ● | ● | — | P3 |
| Inbox triage for new episodes | — | — | — | — | ● | P3 |
| **Playback** | | | | | | |
| Variable speed | ● | ● | ● | ● | ● | MVP |
| Custom skip intervals | — | ● | ● | ● | ● | MVP |
| Sleep timer | ● | ● | ● | ● | ● | MVP |
| Stream or download, auto-download rules | ● | ● | ● | ● | ● | MVP |
| Chapters | ● | ● | ● | ● | ● | MVP basic, P3 skip rules |
| Trim silence | — | — | ● | ● | ● | P3 |
| Voice boost / dialogue enhance | — | ● | ● | ● | ◐ | P3 |
| Auto-skip intro / outro per show | — | — | ● | ● | ● | P3 |
| Transcripts | ● | ● | ◐ | — | ◐ | P3 publisher, P5 generated |
| Bookmarks with notes | — | — | ◐ | — | — | P3 |
| Clip or timestamp sharing | ● | ◐ | ● | ● | ◐ | P4 |
| Video podcasts | ● | ● | ◐ | — | ◐ | P5 |
| **Platform** | | | | | | |
| Lock screen, notification and headset controls | ● | ● | ● | ● | ● | MVP |
| Car (Android Auto / CarPlay) | ● | ● | ● | ● | ● | P4 Android Auto |
| Cast / AirPlay | ● | ● | ● | ● | ◐ | P4 |
| Home-screen widgets | ● | ● | ● | ● | ● | P4 |
| Watch app | ● | ● | ◐ | ● | — | Later |
| Desktop or web app | ● | ● | ● | ◐ | — | MVP Mac, web later |
| **Insight and AI** | | | | | | |
| Listening stats | ● | — | ● | ◐ | ● | P3 |
| AI chapters, summaries, Q&A | ● | ◐ | ◐ | — | — | P5 |
| **Trust and openness** | | | | | | |
| No ads added by the app | — | ● | ◐ | ◐ | ● | Always |
| Works without an account | — | ◐ | ● | ◐ | ● | Always |
| Open-source client | — | — | ● | — | ● | Yes |
| Podcasting 2.0 tags | ◐ | ◐ | ● | ◐ | ● | P3 |

## 3. The Sonic list

### 3.1 Core — the MVP

Everything here is present in all (or all but one) of the apps above.

1. **Library** — grid/list of followed shows, unplayed counts, show page with
   artwork, description and episode list.
2. **Find and follow** — search by name, paste an RSS URL, import OPML. On the
   Mac, following writes to the GitHub library; the phone mirrors it.
3. **Episodes** — show notes with working links and tappable timestamps;
   unplayed / in-progress / played states; mark played; save (star) an episode.
4. **Player** — play/pause, scrubbing, configurable skip back/forward, speed
   from 0.5x to 3x in 0.1 steps, remembered position, basic chapter list.
5. **Up Next** — play next, play last, drag to reorder, continuous play.
6. **Offline** — stream or download; auto-download the newest episodes;
   Wi-Fi-only option; auto-remove after playing; storage overview.
7. **Sleep timer** — minutes, end of episode, end of chapter; fade out.
8. **System controls** — lock screen and notification player on Android, Now
   Playing and media keys on the Mac, headset and Bluetooth buttons, background
   audio, correct handling of calls and other audio.
9. **New episodes** — background refresh and a notification per new episode.
10. **Home** — "Continue listening" and "New from your shows" in one place
    (Spotify's and Apple's strongest everyday screen).
11. **Look and feel** — light/dark, Material You on Android, current macOS
    design language on the Mac.

### 3.2 Best-of — adopted from specific apps

| Taken from | Feature | Phase |
| --- | --- | --- |
| Pocket Casts | Per-show settings: speed, skip intro/outro seconds, auto-download rule, notifications, episode order | P3 |
| Pocket Casts | Folders for shows | P3 |
| Pocket Casts | Smart playlists (rules on show, duration, state, downloaded, age) and manual playlists | P3 |
| Pocket Casts | Archive and auto-archive rules | P3 |
| Pocket Casts | Bookmarks with a note; export as Markdown | P3 |
| Pocket Casts | Stats: time listened, time saved by speed, silence trimming and skips; yearly recap | P3 |
| Pocket Casts | Pre-select chapters to skip; shake to extend the sleep timer | P3 |
| Overcast | Trim silence that shortens pauses without cutting words ("Smart Speed") | P3 |
| Overcast | Voice Boost: loudness normalisation plus speech EQ | P3 |
| Overcast | Priority shows inside a smart playlist | P3 |
| Overcast | Share a clip or a link at a timestamp | P4 |
| Apple Podcasts | Transcript view: follow along, search, tap a line to seek | P3 |
| Apple Podcasts | Generated chapters when the publisher supplies none | P5 |
| Spotify | One feed of new episodes across followed shows | MVP |
| Spotify | "Your Episodes" style saved list | MVP |
| Spotify | Paste a Spotify or Apple Podcasts link to find the show's feed | P2 |
| Spotify | Yearly recap (computed locally) | P3 |
| Castro | Inbox triage with swipe: queue next, queue last, archive; per-show default | P3 |
| AntennaPod | No account, no analytics, no ads; all data exportable | Always |
| AntennaPod | Feeds behind HTTP basic auth | P3 |
| Snipd | Bookmark from the headphones (configurable button gesture) | P3 |
| Snipd | AI summary of an episode or a bookmarked passage | P5 |
| Podcasting 2.0 | Chapters with artwork and links, publisher transcripts, people, funding links, podroll recommendations | P3 |

### 3.3 Platform integrations (P4)

- **Android** — Android Auto, home-screen widget, Cast, voice search through
  the media session, picture-in-picture for video (with P5).
- **Mac** — menu-bar mini player, full keyboard shortcuts, AirPlay picker,
  Shortcuts actions, Spotlight indexing of shows and episodes, widget.

### 3.4 Stretch (P5)

- On-device transcription for episodes without a publisher transcript.
- Generated chapters and summaries from the transcript.
- Ad-segment detection from the transcript, shown as markers on the scrubber,
  with optional auto-skip.
- Video podcasts.

### 3.5 Excluded on purpose

| Not building | Reason |
| --- | --- |
| Ads, tracking, analytics | The reason the project exists |
| Accounts and a sync server | GitHub is the only shared state |
| Comments, polls, ratings, reviews, social feeds | Need a backend and moderation; no value for one listener |
| Server-side recommendations | No server; discovery uses directories, charts and podroll tags |
| Remote control of another device (Spotify Connect) | Needs a live service between devices |
| Streaming payments (value-for-value) | Out of scope |
| Music and audiobooks | Out of scope |

## 4. What a different app can and cannot do about ads

**Goes away:** ads that Spotify itself adds around or inside episodes, banner
ads, and listening-data collection. Sonic adds nothing to the audio.

**Stays:** ads that are part of the audio file — host-read spots, and ads the
show's hosting company stitches in when the file is downloaded. Every RSS app
receives these. Spotify's own position is that podcasts
[may include creator or third-party ads](https://community.spotify.com/t5/Other-Podcasts-Partners-etc/Why-do-i-have-ads-on-my-podcasts-even-with-premium/m-p/7133685)
even on Premium.

**What Sonic does about the ones that stay:**

1. Fast skipping: configurable skip lengths, mappable headset buttons, skip to
   next chapter.
2. Per-show auto-skip of intro and outro.
3. Private ad-free feeds for shows you already pay for (Patreon, Supercast,
   Memberful and similar). These work in any RSS app and are kept off GitHub.
4. Stretch: on-device ad detection (§3.4). Because stitched ads differ per
   download, detection has to run on each device for its own copy of the file.

**Also worth knowing:** a small number of shows are Spotify-only and have no
public RSS feed. The Spotify import step in the plan lists these explicitly so
none disappear silently.
