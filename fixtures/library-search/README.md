# Searching the library

How both apps decide whether something already in the library (a show, a saved
episode, a playlist, an episode of a show) matches what was typed in a search
field. Finding *new* shows is another matter: see `fixtures/directory/`.

`cases.json` holds the cases. The phone (`:core:model`, `SearchTerms`) and the
Mac (`SonicModel`, `SearchTerms`) run them all.

## The rule

Both the query and each field of the item are folded, in this order:

1. canonical decomposition (NFD), then every nonspacing mark (Unicode category
   Mn) is dropped: "é" reads as "e";
2. lower case, and a final sigma "ς" reads as "σ";
3. apostrophes are dropped: `'` U+0027, `‘` U+2018, `’` U+2019, `ʼ` U+02BC and
   the backtick U+0060, so "whats" finds "What's";
4. dashes become spaces: `-` U+002D, U+2010 to U+2015 and U+2212, so "all in"
   finds "All-In" and the other way round.

The query is then split into words at Unicode white space. An item matches when
**every** word is found somewhere in **any** of its fields, in any order, whole
words or not. A query with no words matches everything.

A case gives the `query`, the item's `fields` (null for one that is missing) and
whether it `matches`.
