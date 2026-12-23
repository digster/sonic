# Skipping chapters

What a show's `skipChapters` (`schema/subscriptions.schema.json`) do to its episodes that
have chapters: "Sponsors", say, is always skipped. `cases.json` holds the cases, in two
lists. The phone (`:core:model`, `ChapterSkips`) and the Mac (`SonicModel`, the same name)
run them all.

## `matches`: which chapters a rule means

1. The rule and the chapter's title are folded as in `fixtures/library-search`; then
   everything that is neither a letter nor a number (Unicode categories L and N) parts words.
2. The chapter is meant when the rule's words are in its title one after the other, as
   **whole words**: "ad" is in "Ad break" and not in "Radio days".
3. A rule with no words means nothing, and a chapter without a title is never meant.

## `skips`: what is skipped

1. Chapters that are meant and follow each other are one **range**, from the first one's
   start to the start of the next that is not meant, or to the episode's end (`endMs` null).
   A range holds its start and not its end (`inside`): what comes next is not skipped.
2. When nothing would be left, since every chapter is meant and the first starts within a
   second of the episode's start, nothing is skipped.
3. `starts`: an episode that starts by itself at a place inside a range starts where the
   range ends. Inside one that goes on to the end it starts where it was left.

## In the players

- A range is skipped when playing **reaches** it, or when an episode starts by itself inside
  it. A place that was asked for (a chapter tapped, a timestamp, the scrubber, a skip button)
  is kept: from there the chapter plays to its end.
- Reaching a range that goes on to the episode's end, or one that ends in the show's outro
  (`fixtures/show-skips`), ends the episode as the outro does: it is marked played and Up
  Next goes on. An episode that starts by itself inside one plays on from there.
