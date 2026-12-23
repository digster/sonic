# Searching episodes

How both apps search the episodes of every followed show at once, narrow a list
of episodes with filters, find a moment (a bookmark's note, a transcript's words),
and keep the searches made last. What a word matches is `fixtures/library-search`'s
rule; this folder is about what it is looked for in, and in which order things come.

`cases.json` holds the cases, in four lists. The phone (`:core:model`,
`EpisodeSearch`, `EpisodeFilter`, `MomentSearch`, `RecentSearches`) and the Mac
(the same names in `SonicModel`) run them all.

## `episodes`: which episodes, in which order

1. An episode is found when every word is in its title or in its show's name, and
   **at least one of them is in its title**. A show's name alone finds the show, not
   everything it ever published.
2. Episodes whose title has every word come first, then those that need the show's
   name too. Within each, the newest first (`listedAt`: when it was published, or
   first seen); for equal times by show id, then by episode key, by code point.
3. A query with no words finds every episode: a filter alone narrows a list.
4. A `filter` is of four parts, and an episode has to pass each one that is set:
   - `listened`: `played`; `inProgress`, started and not played; `unplayed`, neither;
   - `downloaded` and `saved`: only those that are;
   - `length`: `short` is under 30 minutes, `medium` from 30 to 60 minutes, both
     included, `long` over 60 minutes. An episode whose length is not known (missing, or
     zero) passes none of them.

## `moments`: notes and transcripts

1. The words of the query have to come to two characters at least, or nothing is
   looked for: one letter is in every paragraph.
2. A bookmark is found by its note alone (its episode is found by its title). The
   one made last comes first; for equal times by id.
3. A transcript is found when one of its **paragraphs** has every word, in what is
   said or in the speaker's name. It is listed once, with the first such paragraph
   and how many there are. Transcripts come in the order of `episodes`, rule 2.
4. Only transcripts that are on the device are searched: those opened before.

## `excerpts`: what is shown of a long text

A result starts at most six words before the first word in which one of the searched
words is found, so that the reason it was found is in sight. `… ` stands for what is
left out, and the rest is joined by single spaces. A text whose word is among its first
seven, or in which there is none (the speaker's name was meant), is shown as it is.
Cutting the end is left to the screen.

## `recent`: the searches made last

1. A search is kept as typed, without the white space around it. One with no words
   is not kept.
2. The latest comes first. One that reads the same as an earlier one (case, accents
   and dashes aside) takes its place at the front, as it was typed now.
3. Ten are kept.

When a search counts as made (a result was opened, or Return was pressed) is each
app's own to say; typing alone is not enough, or every half-typed word would be kept.
Pasted links are not kept.
