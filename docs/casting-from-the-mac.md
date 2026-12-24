# Casting from the Mac

Researched and built on 23 December 2026. The aim: play on Google Home speakers from the Mac app
without Bluetooth, as Spotify does and as Sonic on the phone does. How the code is laid out is in
ARCHITECTURE.md ("Speakers"); this is the protocol, what real speakers do, what was decided, and what
is still to be tried. What was tried is marked *tried*; the rest is read, and says where.

## What was tried on a real one

On the owner's Nest Mini, 23 December 2026, with the Mac's player and library run from a terminal, and
Sonic 0.1.8 on the Android emulator. All of it works now; five faults were found and fixed (next
section, and "What the phone's speaker taught").

- Interrupting Spotify; play from a place, pause, resume, jump, skip, speeds, volume, the next
  episode, back to the Mac.
- **Taking over from the phone app**: the Mac had the episode at once and the sound went on. The phone
  was paused at that place, and closing its app left the speaker playing.
- Quitting and opening again, sleeping and waking (`rest` and `wake`, not a closed lid), an episode's
  end and Up Next after it, an end while asleep.

The installed app, sandboxed and signed with the certificate, asked for the local network, listed the
speakers and played on one (the owner's word, the same evening).

**Not yet:** a lid that is really closed, a speaker group, a connection held for an hour, the media keys, the owner's own phone.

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

The receiver app is Google's Default Media Receiver, `CC1AD845`, as on the phone: `LAUNCH` it, say
`CONNECT` to its `transportId`, then `LOAD`. `PING` and `PONG` on
`urn:x-cast:com.google.cast.tp.heartbeat` keep the connection.

## The permission for the local network

From Apple's TN3179, "Understanding local network privacy":

- Browsing Bonjour and connecting to a device in the house both need it. macOS asks once.
- The app needs `NSLocalNetworkUsageDescription`, and `_googlecast._tcp` in `NSBonjourServices`.
- macOS knows the app **by its code signature**, and Apple says to sign with an Apple-issued identity
  for that to be reliable. Sonic is signed to run locally (`CODE_SIGN_IDENTITY = "-"`), which gives
  every build another signature.

So Sonic is signed with the owner's Apple Development certificate (`scripts/mac.sh sign`). The team's
id stays out of this public repository, in a git-ignored `.xcconfig` that the project includes when
it is there; without it the app is signed to run locally, as on GitHub. The Keychain asks once more
for the Google Drive item after the change, as the app's signature is another.

## A library, or our own

| | |
| --- | --- |
| [SwiftCast](https://github.com/CreatureSurvive/SwiftCast) | MIT, Swift 6, macOS 14 and later, no dependencies, on `Network.framework`. Does everything needed: finding, groups, load, seek, speed, volume, coming back after a break. First released in September 2026, six commits, hardly any users. |
| [sebdroid's fork of it](https://github.com/sebdroid/SwiftCast) | Nine commits further (October 2026) with real fixes: a crash on large numbers, error answers taken for success, speakers that vanish too soon. Start reading here. |
| [CastKit](https://github.com/Highnote-Labs-LLC/CastKit) | MIT, active in December 2026, needs swift-protobuf, built around SwiftUI. Not looked at closely. |
| [OpenCastSwift](https://github.com/mhmiles/OpenCastSwift) | The oldest and best known. Nothing since 2019. |

**Decided: our own small client**, `SonicCast`. Sonic needs finding, one connection, and about ten
messages; the parts that are hard (what a speaker's word means, below) are Sonic's own either way,
and one person's three-month-old package would hold up every release.

## What the Mac's first hour on a speaker taught (*tried*)

- **`LOAD` can be answered before there is anything to hear**, when the app has just started: `IDLE`,
  at 0 seconds, with `extendedStatus.playerState` `LOADING` beside it. It is neither a failure nor a
  place.
- **Setting the level unmutes.** Mute has to be asked for again after it.
- **A speed is not what it says.** Asked for 1.2, 1.5 and 2, the Nest Mini went at 1.0, 1.2 and 1.6,
  by its own places. A guess from the clock is minutes ahead after an episode, so a speaker that plays
  is asked every five seconds (`GET_STATUS`), and its pace is learnt.
- **`QUEUE_UPDATE` with new `customData` is accepted and has no effect** that anyone can see, on the
  item or later. `QUEUE_INSERT` *before* the current item is told to everyone with the whole queue,
  and what it adds is never played: that is how taking over leaves its name.
- **A status goes to everyone with the number of the request that caused it.** Two devices that both
  count from 1 take each other's answers for their own; numbers start anywhere now.
- **After the end of an episode the speaker says nothing of it**: the app still runs, with an empty
  status. Asked later, an end and a stop look the same.
- On Android, `setStopReceiverApplicationWhenEndingSession(true)` stops the speaker at every end of a
  session, whatever `endCurrentSession(false)` was told.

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

## What the owner decided

- **The Mac may sleep** while a speaker plays. The speaker plays the episode to its end; Up Next, the
  skips and the sleep timer wait until the Mac is awake, and nothing starts by itself then.
- **Quitting Sonic leaves the speaker playing.** Opening it again finds the episode.
- **A busy speaker may be interrupted** without asking. The list says what it is busy with.
- **The Mac takes over what the phone plays** on a speaker, as it is.

## What follows from that, and is not solved

- An episode that ends while nobody listens for it is not marked played, if the speaker has forgotten
  it by the time it is asked: its place is the last one known. Guessing would lose a place whenever
  someone stopped it by voice.
- A phone with Sonic 0.1.7 or older does not read the note and does not let go: update both.
