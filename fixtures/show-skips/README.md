# Skipping a show's intro and outro

What a show's `skipIntroSec` and `skipOutroSec` (`schema/subscriptions.schema.json`)
do to an episode. `cases.json` holds the cases. The phone (`:core:model`,
`EpisodeTrim`) and the Mac (`SonicModel`, `EpisodeTrim`) run them all.

## The rules

1. A skip that is absent or 0 does nothing.
2. When the episode's length is known and the two skips together are as long as
   the episode, or longer, neither applies: a two-minute trailer still plays.
3. **Intro.** An episode that starts by itself (Play, Up Next, going on where it
   stopped) starts at the end of the intro when its place is before that. A
   place that was asked for (a timestamp, a chapter, the scrubber) is kept.
4. **Outro.** It begins `skipOutroSec` before the end, so it needs the length;
   with no length there is none. When playing reaches it, the episode has ended:
   it is marked played and Up Next goes on. Jumping into the outro, or starting
   there, plays to the real end.

A case gives the skips and the length in seconds (null for one that is not
known) and what comes of them: `introEnd` (0 for none), `outroStart` (null for
none) and, for some places the episode was left at, where it `starts`.
How "reaching" the outro is noticed is each player's own business, and tested there.
