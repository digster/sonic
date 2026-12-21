# Finding shows: the directory, pasted links and Spotify pages

Search in both apps, and the Spotify import, find a show's RSS feed in three
ways: by asking a podcast directory, by reading a link the owner pastes, and,
for a Spotify link, by reading the show's name from its page and asking the
directory for it. This folder fixes how each answer is read, so the apps and
the reference agree case by case.

`tools/` holds the reference (`sonic_tools/discovery.py`), and
`tools/tests/test_discovery_fixtures.py` checks it against every case here.
The apps read the same cases: `SonicDirectory` in `apps/apple/SonicKit`.

The answers here are **synthetic**: shows, people and addresses are invented.
Each case copies the shape of a real answer, seen in December 2026.

## Layout

```
fixtures/directory/
├── README.md                    # this file: the rules
├── itunes/
│   ├── manifest.json            # every case: answer file, expected file, what it covers
│   ├── <case>.response.json     # the directory's answer, byte for byte
│   └── <case>.expected.json     # what a reader makes of it, in canonical JSON form
├── links.json                   # pasted text, and what it is
└── spotify/
    ├── manifest.json            # every case: page file, link kind, expected output
    └── <case>.html              # a Spotify page, cut down to what matters
```

Compare outputs in the canonical form of `schema/README.md` (sorted keys,
two-space indent), so a byte comparison is enough.

## The directory: the iTunes Search API

Apple's [iTunes Search API](https://performance-partners.apple.com/search-api)
needs no key. Search asks
`https://itunes.apple.com/search?media=podcast&entity=podcast&term=…&limit=…&country=…`;
an Apple Podcasts link is looked up with
`https://itunes.apple.com/lookup?id=…&entity=podcast&country=…`. Both answer
with the same shape, read by the same rules. Apple asks clients to stay near
20 requests a minute; each app spaces its requests out and remembers answers.

A reader turns the answer's bytes into `{"shows": [...]}`, in the answer's
order, or into `{"error": "not-json"}` or `{"error": "not-directory"}`.

1. **JSON.** The bytes are read with the strict reader of `schema/README.md`
   ("Reading a file"). Anything it refuses is `not-json` (an HTML error page,
   for example).
2. **Shape.** The value must be an object. Its `results` must be an array; a
   missing `results` is an empty one. Anything else is `not-directory`.
   `resultCount` is ignored.
3. **Which results count.** A result is left out unless all of these hold:
   - it is an object, and its `kind` is the string `podcast` (a lookup can
     answer with an artist or an episode);
   - its `collectionId` is an integer literal (no fraction, no exponent) from
     1 to 2^53 − 1;
   - its `feedUrl`, trimmed, starts with `http://` or `https://` (ASCII letters
     in any case) and has more after it. Shows only on Apple Podcasts, such as
     subscription shows, have no feed and are left out.
4. **Duplicates.** A result is left out when its id, or its trimmed feed
   address (compared exactly, case included), is one a kept result before it
   already had. The directory sometimes lists one show twice.
5. **Fields.** Each show has every key below; a value the result lacks, or
   that the rules cannot use, is `null`. "Trimmed" removes leading and
   trailing Unicode `White_Space` characters; a string that is empty after
   trimming counts as missing; a value of the wrong JSON type counts as missing.

   | Key | From |
   | --- | --- |
   | `id` | `collectionId` |
   | `feedUrl` | `feedUrl`, trimmed |
   | `title` | `collectionName`, trimmed; else `trackName`, trimmed |
   | `author` | `artistName`, trimmed |
   | `artworkUrl` | the first of `artworkUrl600`, `artworkUrl100`, `artworkUrl60`, `artworkUrl30` that, trimmed, starts with `http://` or `https://` |
   | `episodeCount` | `trackCount`, when it is an integer literal from 0 to 2^53 − 1 |
   | `genre` | `primaryGenreName`, trimmed |

## Pasted text: what the search field was given

The search field takes words, a feed address, or a link to a show on Apple
Podcasts or Spotify. `links.json` lists inputs and what each is. A reader
gives one of these objects:

| Output | Meaning |
| --- | --- |
| `{"kind": "empty"}` | Nothing but white space |
| `{"kind": "terms", "text": …}` | Words to search the directory for |
| `{"kind": "feed", "url": …}` | A web address to follow as a feed |
| `{"kind": "apple", "id": …}` | An Apple Podcasts show, by its directory id |
| `{"kind": "spotify-show", "id": …}` | A Spotify show |
| `{"kind": "spotify-episode", "id": …}` | A Spotify episode (its page names the show) |
| `{"kind": "unsupported", "service": …}` | A link Sonic cannot use: `"apple"` or `"spotify"` for other pages there (a channel, a playlist, a short link), `null` for an address that is not on the web |

The rules, in order:

1. **Trim** the text (Unicode `White_Space`). Nothing left: `empty`.
2. **Spotify URIs.** Text starting with `spotify:` (any case) is
   `spotify:show:<id>` or `spotify:episode:<id>`, where `show` and `episode`
   are lower case and `<id>` is exactly 22 ASCII letters and digits. Anything
   else starting with `spotify:` is `unsupported`, service `spotify`.
3. **Is it an address?** The text is an address when it contains `://`,
   starts with `feed:` (any case), or has no white space and contains both a
   `.` and a `/`. Otherwise go to step 6.
4. **Normalise** the address with the feed address rules both apps already
   use for following: podcast-app schemes (`feed://`, `itpc://`, `pcast://`,
   `podcast://`) become `https://`, `feed:https://…` loses its prefix, an
   address without a scheme gets `https://`, and only `http` and `https`
   remain. An address with white space inside, or another scheme, is
   `unsupported` with service `null`.
5. **Which site.** The host is what follows `://` up to the first `/`, `?` or
   `#`, after any `user@` and without any `:port`, with ASCII capitals made
   small (nothing else) and without a leading `www.`. The path is what follows
   the host up to the first `?` or `#`, split on `/` with empty segments
   dropped. Only ASCII digits count as digits.
   - **Apple** (`podcasts.apple.com`, `itunes.apple.com`): when a segment
     `podcast` is followed, at any distance, by a segment `id<digits>`, the
     first such segment gives the id (1 to 2^53 − 1). An episode link has the
     show's id in its path and the episode in `?i=`, so it gives the show.
     Anything else on these hosts is `unsupported`, service `apple`.
   - **Spotify** (`open.spotify.com`, `play.spotify.com`, `spotify.link`,
     `spotify.app.link`): leading segments `embed` and `intl-<anything>` are
     skipped; then a segment `show` or `episode` and an id of exactly 22 ASCII
     letters and digits make `spotify-show` or `spotify-episode`. Anything else
     (playlists, artists, short links that need a browser) is `unsupported`,
     service `spotify`.
   - Any other host: `feed`, with the normalised address.
6. **Words.** Otherwise `terms`, with each run of white space made one space.

## Spotify pages: the show's name

Spotify shares no feed addresses, and its API needs a signed-in account. What
it does share is a page for every show and episode
(`https://open.spotify.com/show/<id>`), whose link-preview tags name the show.
Its oEmbed endpoint is no help: for a show it gives the title of the latest
episode. The app fetches the page (asking for English), reads the name, and
searches the directory for it.

`spotify/manifest.json` gives each page with the kind of link it came from.
A reader gives `{"title": …, "publisher": …}` or `{"error": "no-show"}`.

1. **Tags.** A tag starts at `<meta` (any case) followed by white space, `/`
   or `>`. Attributes follow: a name (any characters but white space, `/`,
   `>` and `=`), then optionally `=` and a value, with white space allowed
   around the `=`. A value is in double quotes, in single quotes, or runs to
   the next white space or `>`. A `/` between attributes is skipped, and the
   tag ends at the first `>` outside a value (or at the end of the page).
   Attribute names compare in ASCII lower case; white space here is HTML's
   (space, tab, LF, FF, CR).
2. **Keys.** A tag's key is its `property` attribute, else its `name`. The
   first tag whose key is `og:title`, and the first whose key is
   `og:description`, give their `content` (a tag without `content` gives
   nothing, and the search goes on).
3. **Text.** In a value, numeric character references (`&#39;`, `&#x27;`)
   and the named ones `amp`, `lt`, `gt`, `quot`, `apos` and `nbsp` are
   decoded; a reference that is not closed by `;`, or any other name, stays as
   written. A numeric reference to 0, a surrogate or past U+10FFFF reads as
   U+FFFD. Then the value is trimmed and each run of Unicode `White_Space`
   becomes one space.
4. **Parts.** The description is split on the middle dot (`·`, U+00B7), and
   each part is trimmed.
5. **A show's page** (`spotify-show`): the title is `og:title`. The
   description reads `Podcast · <publisher> · <about the show>`: when it has at
   least two parts and the first is `Podcast`, the second, if not empty, is
   the publisher. Otherwise the publisher is `null`.
6. **An episode's page** (`spotify-episode`): the description reads
   `<show> · Episode`. When it has at least two parts, every part but the
   last, joined by ` · `, is the title (a show's name may hold a middle dot),
   and the publisher is `null`.
7. A page without a title by these rules, or whose title is empty, is
   `no-show`.
