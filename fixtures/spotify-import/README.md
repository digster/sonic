# The Spotify import: reading the library and matching it

Spotify shares no feeds and offers no export, so the import reads the owner's
library from Spotify's Web API, finds each followed show's feed in a podcast
directory by its name, and finds each saved episode in its show's feed by title
and date. A wrong match is worse than none: the owner would follow the wrong
show, or keep the wrong episode, and might not notice. So the rules are strict,
and what they leave out is shown to the owner instead.

`tools/` holds the reference (`sonic_tools/spotify_import/matching.py` and
`spotify.py`), and `tools/tests/test_spotify_import_fixtures.py` checks it
against every case here. The Mac app's import reads the same cases:
`SonicSpotify` in `apps/apple/SonicKit`. How the directory's own answers are
read is `fixtures/directory/README.md`.

The cases are **synthetic**: shows, people and addresses are invented. The
pages copy the shape of real ones, as Spotify's reference describes them in
December 2026.

## Layout

```
fixtures/spotify-import/
├── README.md                    # this file: the rules
├── titles.json                  # titles folded, and how alike two titles are
├── shows.json                   # a Spotify show and the directory's results for it
├── episodes.json                # a saved episode and its show's feed
└── library/
    ├── manifest.json            # every case: page file, expected file, what it covers
    ├── <case>.response.json     # a page of the library, byte for byte
    └── <case>.expected.json     # what a reader makes of it, in canonical JSON form
```

## Titles

**Folding** makes titles that differ only in writing the same:

1. Unicode NFKD.
2. Characters with a canonical combining class other than 0 are dropped: accents
   go, and so do marks such as the virama.
3. Each character becomes its small form (Unicode's lower-case mapping of the
   character alone, whatever is around it). Then `ß` and `ẞ` become `ss`, and
   `ς` becomes `σ`.
4. `&` becomes `and`, a word of its own.
5. Every run of characters that are not letters (general category L), numbers
   (any numeric type) or `_` becomes one space, and spaces at the ends go.
6. A leading `the ` goes, once.

**Similarity** of two titles is a number from 0 to 1. If either folds to nothing
it is 0; if both fold to the same it is 1. Otherwise it is `2 × M ÷ T`, where `T`
is the number of code points in both folded titles together and `M` counts the
ones they share (Ratcliff and Obershelp's "gestalt" matching, Python's
`difflib.SequenceMatcher` with `autojunk` off): find the longest run of code
points that is in both, the earliest in the left title among equals, then the
earliest in the right; count it; and do the same with what is left of it in both
and with what is right of it in both. The order of the two titles matters, so
Spotify's is always the left one.

`titles.json` has both: `folded` and `similarity` (compare to within 1e-12).

## Shows

`shows.json` gives a Spotify show (`name`, and `publisher` or `null`) and the
directory's `results` for it (`title` and `author`, either possibly `null`), and
expects them `ranked`, best first, by index, and the index of the one `taken`
without asking, or `null`. A `null` title or author is an empty one.

- A result's **score** is the similarity of the show's name and its title, plus a
  tenth of the similarity of the publisher and the author when there are both. It
  is rounded to three decimals: the double's exact value, halves to even.
- **Ranked**: by score, highest first. Equal scores keep the directory's order.
- **Taken**: the first in that ranking whose title alone has a similarity of 0.85
  or more and, unless that similarity is 1, whose author has a similarity to the
  publisher of 0.5 or more. The second condition holds only when both are known:
  one that is `null`, or folds to nothing, is no objection. A few letters may be
  all that parts two shows (the real directory answered "Hardcore History" with
  "Hardcore Historians", by someone else). The publisher never makes up for a
  name that is too far off.

## Saved episodes

`episodes.json` gives a saved episode (`title`, and `releaseDate` as a day or
`null`) and the `items` of its show's feed in the feed's order (`title` or `null`,
`publishedAt` or `null`), and expects the index of its `match`, or `null`.

- **Exact**: the similarity of the two titles is 1. **Near**: it is 0.9 or more,
  and the titles have the same numbers. A title's numbers are the runs of ASCII
  digits in the folded title, in order, without leading zeros. They are the same
  when the lists are equal or either is empty.
- **Days apart** are counted between the release day and the item's date in UTC.
- With a release day: an exact title is accepted up to 7 days apart, a near one
  up to 2. An item without a date is accepted only for an exact title, and counts
  as 7 days apart. Of the accepted, an exact title comes before a near one
  whatever their dates (a daily show's titles may differ by a digit), then the
  fewest days apart, then the more similar title, then the feed's order.
- Without a release day: only an exact title, and only when exactly one item has it.

## The library's pages

`GET https://api.spotify.com/v1/me/shows` lists the shows the owner follows and
`GET https://api.spotify.com/v1/me/episodes` the episodes they saved, 50 at most
to a page. A reader turns a page's bytes, and which of the two it is, into
`{"shows": [...], "next": …}` or `{"episodes": [...], "next": …}`, in the page's
order, or into `{"error": "not-json"}` or `{"error": "not-page"}`.

1. The bytes are read with the strict reader of `schema/README.md`. Anything it
   refuses is `not-json`.
2. The value must be an object whose `items` is an array, else `not-page`.
3. `next` is `null` (or missing) on the last page. Otherwise it must be a string
   starting with `https://api.spotify.com/v1/`, else `not-page`: the next request
   carries the owner's access token, which must not go anywhere else.
4. An item's `show` (or `episode`) must be an object whose `id` is a string that
   is not empty, else the item is left out. So is one whose id an earlier item of
   the page had. An episode's own `show` must be one by the same rule: without it
   there is nothing to look for. Spotify has sent episodes that are gone as `null`.
5. Fields, trimmed of Unicode `White_Space`; one that is missing, of another type
   or empty is `null`, but a `name` is then the empty string:

   | Key | From |
   | --- | --- |
   | `id` | `id`, as it is |
   | `name` | `name` |
   | `publisher` (shows) | `publisher` |
   | `url` | `external_urls.spotify`, when it starts with `https://` |
   | `releaseDate` (episodes) | `release_date`, when `release_date_precision` is `day` or missing, and it is a day that exists written `YYYY-MM-DD` (not trimmed) |
   | `show` (episodes) | the episode's `show`, with the keys of a show |
