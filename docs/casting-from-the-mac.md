# Casting from the Mac

Research, 23 December 2026. **Nothing of this is built.** The aim: play on Google Home speakers
from the Mac app without Bluetooth, as Spotify does and as Sonic on the phone now does
(ARCHITECTURE.md, "Casting"). What was tried is marked *tried*; the rest is read, and says where.

## In short

It can be done, and most of the work on the phone's side carries over. Google has no Cast kit for
Mac apps (Android, iOS and the web only), so Sonic would speak the protocol itself. Do these in
order:

1. Sign the Mac app with an Apple Development certificate. Without that macOS's permission for the
   local network is unreliable, and nothing else can be trusted to keep working.
2. Find the speakers, and connect to one.
3. A `SpeakerEngine` beside `AVPlayerEngine`, and the handover between the two.
4. The list of speakers in the player bar.

## What works from this Mac (*tried*)

With a small script outside the app (Python's standard library, about 60 lines):

- **Finding:** Bonjour, `_googlecast._tcp`. Every speaker and speaker group answered within two
  seconds. The TXT record has the name (`fn`), the model (`md`) and what it can do (`ca`).
- **Connecting:** TLS to the host and port that Bonjour gives. Port 8009 for a speaker; a **group has
  a port of its own**, on the host of one of its speakers. The certificate is self-signed, so it is
  not checked. No sign-in and no device authentication were asked for.
- **Messages:** four bytes of length (big-endian), then a protobuf `CastMessage`: `1` version (0),
  `2` source, `3` destination, `4` namespace, `5` payload type (0, text), `6` the JSON itself. Small
  enough to write by hand; no protobuf library is needed.
- **Asking and commanding**, each after a `CONNECT` on `urn:x-cast:com.google.cast.tp.connection`:
  - `urn:x-cast:com.google.cast.receiver`, to `receiver-0`: `GET_STATUS`, and `SET_VOLUME` with a
    level or a mute. The answer lists the running app with its `transportId`.
  - `urn:x-cast:com.google.cast.media`, to that `transportId`: `GET_STATUS`, `PAUSE`, `PLAY`, `STOP`
    with the `mediaSessionId`. The phone followed a pause made this way to the millisecond.

Not tried from the Mac: `LAUNCH` of Google's Default Media Receiver (`CC1AD845`, which the phone
uses) and `LOAD`, a connection held for hours (it needs a `PING` and `PONG` on
`urn:x-cast:com.google.cast.tp.heartbeat`), a group, and any of it from inside the sandboxed app.

## The permission for the local network

From Apple's TN3179, "Understanding local network privacy":

- Browsing Bonjour and connecting to a device in the house both need it. macOS asks once.
- The app needs `NSLocalNetworkUsageDescription`, and `_googlecast._tcp` in `NSBonjourServices`.
- macOS knows the app **by its code signature**, and Apple says to sign with an Apple-issued identity
  for that to be reliable. Sonic is signed to run locally (`CODE_SIGN_IDENTITY = "-"`), which gives
  every build another signature.

The owner's Mac already has an Apple Development certificate. To settle on the way:

- The team's id should not go into this public repository: a git-ignored `.xcconfig` that the project
  includes when it is there, with signing to run locally as the fallback, so GitHub's job goes on
  without a certificate (`keystore.properties` does the same for the phone).
- The Keychain will ask once more for the Google Drive item, as the app's signature is another.
- The sandbox's outgoing connections are on already. Whether it lets the browsing through as it is
  has to be tried; the script above ran in a terminal, which proves nothing about the app.

## A library, or our own

| | |
| --- | --- |
| [SwiftCast](https://github.com/CreatureSurvive/SwiftCast) | MIT, Swift 6, macOS 14 and later, no dependencies, on `Network.framework`. Does everything needed: finding, groups, load, seek, speed, volume, coming back after a break. First released in September 2026, six commits, hardly any users. |
| [sebdroid's fork of it](https://github.com/sebdroid/SwiftCast) | Nine commits further (October 2026) with real fixes: a crash on large numbers, error answers taken for success, speakers that vanish too soon. Start reading here. |
| [CastKit](https://github.com/Highnote-Labs-LLC/CastKit) | MIT, active in December 2026, needs swift-protobuf, built around SwiftUI. Not looked at closely. |
| [OpenCastSwift](https://github.com/mhmiles/OpenCastSwift) | The oldest and best known. Nothing since 2019. |

**Recommended: our own small client**, with the fork as the reference. Sonic needs finding, one
connection, and about ten messages, which is a few hundred lines; the parts that are hard (what a
speaker's word means, below) are Sonic's own either way. The other way is a pinned copy of the fork.
Do not follow either by version: one person's three-month-old package would hold up every release.

## Where it goes in the Mac app

- `Player` talks to a `PlayerEngine` (`SonicPlayback/PlayerEngine.swift`): load, play at a rate,
  pause, seek, and events for the status, the place about twice a second, the end and a failure. A
  `SpeakerEngine` fits that. The skips of intros, outros and chapters go by the places the engine
  reports, so they should work unchanged.
- To change: `Player` is given one engine for good, and has to take over an episode from one to the
  other; `load` has only an address, and a speaker with a screen wants the title and the artwork.
- `setSound` (trim silence, voice boost) and `setVolume` (the sleep timer's fade) do nothing on a
  speaker. Speeds end at 2.
- The address: the publisher's, never a downloaded file, and through `AudioRoute` for a plain one.
- Now Playing and the media keys go on working from the Mac, as they follow `Player`.

## What the phone's speaker taught (*tried*, on a real one)

- **It only speaks up when something changes.** Minutes of playing are no change: when it stops or
  fails, take the place from the last known one plus the time gone by, not from its last message.
- **It says "idle" for an end, a stop and an error alike.** The reason is in `idleReason`.
- **It can give up on an episode that is fine.** Once, after jumps to the very end and back while
  paused. Loaded again at the same place it played on; the phone does that once by itself.
- **Jumps can take 20 seconds**, as the speaker fetches anew through all of the publisher's redirects.
- **Others command it too**: a voice, a touch, another phone. Its word wins over what was asked.
- **It may be busy.** Connecting ends what is playing there. The status says so beforehand, which
  Google's kit for the phone does not show; the Mac could ask first.

## To decide with the owner

- Should the Mac stay awake while a speaker plays? If it sleeps, the speaker plays on to the end of
  the episode, but Up Next, the skips and the sleep timer stop, and the place is only known again
  when the Mac wakes.
- Quitting Sonic: stop the speaker, or let it play the episode out?
- Should the Mac see that the phone is casting, and take it over? The status has what is needed.
