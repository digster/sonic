# Digests

What an app does with a digest: what Sonic on the Mac made of an episode by listening to it
(`schema/digests.schema.json`). Only the Mac makes them; the Mac and the phone use them by the
same rules. `cases.json` holds the cases, in two lists. The phone (`:core:model`,
`EpisodeDigest` and `ChapterSkips`) and the Mac (`SonicModel`, the same names) run them all.

## `fits`: when its times hold

Many shows have their ads put in at download, so two devices can hold different audio of one
episode. A place in one copy is then another place in the other. What gives it away is the
length: a digest carries that of the audio it was made from (`audioMs`), and its times hold only
in audio of that length, give or take **2,000 ms** (players round, and an ad is longer than that).

1. The length is the one the player found in the audio, never the one the feed claims.
2. Until it is known, the times do not hold.
3. When they do not, its ads, its chapters and the starts of its transcript's paragraphs are not
   used. Its summary and the transcript's text are.

Two copies with different ads of the same length together have their ads in the same places, so
the times hold there too.

A page that lists an episode's chapters may list a digest's before anything was played, as they
help to decide whether to listen; once the audio's length is known, rule 3 holds there too.

## `skips`: ads and the chapters a show skips

With "Skip ads" on, the ads of a digest that fits join the ranges that the show's rules skip
(`fixtures/chapter-skips`), and are skipped in the same way: when playing reaches one, or when an
episode starts by itself inside one, and not when the listener asked for a place in it.

1. An ad that does not end after its start is left out.
2. One that ends within 3,000 ms of the episode's end goes on to it (`endMs` null).
3. Ranges that overlap, or with 1,000 ms or less between them, are one.
4. When nothing would be left (one range, from the first second to the end), nothing is skipped.

## Chapters

The publisher's chapters come first. A digest's are used when there are none and it fits.
