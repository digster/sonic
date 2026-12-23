# The feed corpus

Both apps read podcast feeds with their own parsers. This folder fixes what
"reading a feed" means, so the two parsers agree field for field: a set of
small feeds, each with the exact output a reader must produce, and the rules
behind that output.

The feeds here are **synthetic**. Shows, people and text are invented; each
case copies the *shape* of something real feeds do, found in a survey of 37
real feeds (below). Real feeds are checked too, but never committed: the
**live check** downloads them on demand into a git-ignored folder.

`tools/` holds the reference reader (`sonic_tools/feeds/reader.py`). The
expected outputs are its output, reviewed case by case, and
`tools/tests/test_feed_corpus.py` restates each case's point by hand.

## Layout

```
fixtures/feeds/
├── README.md                 # this file: the rules and the survey
├── normalised.schema.json    # the shape of a reader's output
├── cases/
│   ├── manifest.json         # every case: feed file, expected file, feed URL, what it covers
│   ├── <case>.xml            # the feed, byte for byte
│   └── <case>.json           # the expected output, in canonical JSON form
├── live-feeds.json           # addresses of 37 public feeds for the live check
└── live/                     # created by the live check; ignored by git
```

## The output

A reader turns a feed's bytes, plus the address the owner follows it at, into
one JSON object: `feed` (the show), `items` (in document order) and `skipped`
(items left out, by position from 0). A feed that cannot be read gives
`{"error": "not-xml"}` or `{"error": "not-rss"}`. Every key is always present;
a value the feed lacks, or that the rules cannot use, is `null`.
`normalised.schema.json` lists the fields. Compare outputs in the canonical
form of `schema/README.md` (sorted keys, two-space indent), so a byte
comparison is enough.

## The rules

### Bytes and XML

The reader decodes the bytes itself, in this order, before any XML parser sees
them. XML parsers disagree on every step (Android's replaces bad bytes with
U+FFFD, Python's expat cannot read Shift_JIS, Java's `$`…), so the steps are
part of the contract:

1. **Encoding.** A byte-order mark decides it (UTF-8, UTF-16 LE, UTF-16 BE)
   and is dropped. Otherwise the `encoding` of the XML declaration, looked for
   after any leading XML whitespace (`<?xml version="1.0" encoding="…"?>`).
   Otherwise UTF-8. A charset sent in the HTTP `Content-Type` is ignored, so
   the same bytes always read the same way.
2. **Strict decoding.** Bytes that are not valid in that encoding, or an
   encoding name the platform does not know, give `not-xml`. Use the IANA
   names (`UTF-8`, `ISO-8859-1`, `windows-1252`, `Shift_JIS`, `UTF-16`…).
3. **Clean-up of the text.** Leading XML whitespace is dropped (some tools
   write blank lines before `<?xml`, which XML forbids). Every CR LF and every
   lone CR becomes LF, as XML's own end-of-line handling does. Raw characters
   that XML 1.0 forbids (C0 controls other than tab, LF and CR, and U+FFFE,
   U+FFFF) are removed, so one stray control character pasted into show notes
   does not make a feed unreadable. A *reference* to a forbidden character
   (`&#1;`) is still an error.
4. **Refusals.** Empty after step 3, or declaring an internal DTD subset
   (`<!DOCTYPE rss [ … ]>`, the entity-expansion attack vector): `not-xml`.
   An external DOCTYPE alone is allowed and is never fetched.
5. **Parsing** the text as namespace-aware XML; the declaration's encoding no
   longer matters. Not well-formed (including undefined entities such as
   `&nbsp;`, unbound prefixes and forbidden character references): `not-xml`.
   Attribute values are normalised as XML says: tab, LF and CR become spaces.
6. Well-formed, but the root is not `rss` or it has no `channel`: `not-rss`.
   Atom and RSS 1.0 (RDF) feeds are not read.

### Finding elements

- By **namespace URI, never by prefix**. Two URIs match when they are equal
  after lowercasing, dropping a leading `http://` or `https://` and dropping
  trailing slashes. The namespaces used:

  | Name | URI |
  | --- | --- |
  | RSS | none (no namespace) |
  | iTunes | `http://www.itunes.com/dtds/podcast-1.0.dtd` |
  | Podcast | `https://podcastindex.org/namespace/1.0`, or the legacy `https://github.com/Podcastindex-org/podcast-namespace/blob/main/docs/1.0.md` |
  | Content | `http://purl.org/rss/1.0/modules/content/` |

- Only **direct children** count: the channel's title is `channel/title`,
  never `channel/image/title`. Items are the channel's direct `item` children.
- When an element repeats, **the first** one is used.

### Text

- An element's text is **all character data inside it**: text and CDATA,
  including the text of child elements, in document order. Comments and
  processing instructions are not text. (Most pull parsers stop at the first
  child element or return only the first text node; both are wrong here.)
- **Trimmed** values lose XML whitespace (space, tab, CR, LF) at both ends.
  Other spaces, such as U+00A0, are ordinary characters. An empty value is
  `null`.
- **One-line** values are trimmed, and every run of XML whitespace inside
  becomes one space: `language`.
- **Titles and names** (feed title, author, item title) are first decoded
  once more, then made one line. The extra decoding is a single left-to-right
  pass that replaces `&#NNN;`, `&#xHH;` and the five XML entities (`&amp;`
  `&lt;` `&gt;` `&quot;` `&apos;`). So a title escaped twice by its publisher,
  `&amp;amp;`, reads `&`; escaped three times it reads `&amp;`. Other named
  entities (`&nbsp;`) and references to impossible characters (`&#0;`,
  surrogates, above U+10FFFF) are left as written.
- **Descriptions** are trimmed only. HTML inside them is kept as text, for the
  app to render.

### Values

- **URLs** are trimmed and must then match `^https?://` (scheme in any case)
  with no whitespace anywhere; otherwise `null`. Nothing else is changed, and
  relative URLs are not resolved.
- **Whole numbers** (season, episode) are ASCII digits only (leading zeros
  allowed) up to 2³¹ − 1. `0` is a valid season.
- **Enclosure length** follows the same rule up to 2⁵³ − 1, and `0` (which
  publishers use for "unknown") is `null`.
- **Digits are ASCII** everywhere, in every grammar: `١٢` is not 12. Python's
  `\d` and Swift's regex `\d` match other digits by default; Kotlin's does not.
- **Flags** (`itunes:explicit`): `yes`, `true`, `explicit` are true; `no`,
  `false`, `clean` are false, in any case, trimmed. Anything else is `null`.
- **Keywords**, lowercased and trimmed: `itunes:type` is `episodic` or
  `serial`; `itunes:episodeType` is `full`, `trailer` or `bonus`. Anything
  else is `null`.
- **Durations** (`itunes:duration`) give whole seconds: `SSS`, `M:SS` or
  `H:MM:SS`, where the first part has any number of digits and later parts are
  below 60. A fraction at the end is dropped. Zero, more than 2³¹ − 1, or any
  other form (such as `PT45M`) is `null`.
- **Dates** (`pubDate`) give a canonical UTC timestamp (`…T12:00:00.000Z`):
  - RFC 822 and its common variants: optional weekday (never checked) and
    comma; a day of one or two digits; a month as its English name or any
    prefix of it of three letters or more (`Dec`, `Sept`, `December`), with an
    optional dot; a year of four digits, or two (below 50 is 20xx, otherwise
    19xx); `H:MM` or `H:MM:SS` with hours 0 to 23 and seconds 0 to 59; an
    optional zone. Zones: `+HHMM` or `+HH:MM` (hours up to 23), `UT`, `UTC`,
    `GMT`, `Z`, `EST`, `EDT`, `CST`, `CDT`, `MST`, `MDT`, `PST`, `PDT`. Any
    other letters, and no zone at all, are read as UTC.
  - ISO 8601: `YYYY-MM-DD`, optionally followed by `T` (or a space) and
    `HH:MM`, `HH:MM:SS` or `HH:MM:SS.fff…`, and an optional `Z` or offset. A
    date alone is midnight UTC; a fraction is truncated to milliseconds.
  - Anything else, an impossible date (30 February), or one that falls outside
    years 1 to 9999 in UTC, is `null`.

### The show

| Field | From |
| --- | --- |
| `id` | The Drive contract's show id (`schema/README.md`): `podcast:guid` if it is a UUID, else derived from the followed address |
| `podcastGuid` | `podcast:guid`, trimmed, as written |
| `title` | `title` (title rules) |
| `author` | `itunes:author`, else `author` (title rules) |
| `description` | `description`, else `itunes:summary` |
| `link` | `link` (URL) |
| `imageUrl` | `itunes:image/@href`, else `image/url` (URL) |
| `language` | `language` (one line, case kept) |
| `explicit` | `itunes:explicit` (flag) |
| `type` | `itunes:type` (keyword) |
| `newFeedUrl` | `itunes:new-feed-url` (URL) |
| `people` | Every `podcast:person` (below) |
| `funding` | Every `podcast:funding` (below) |
| `podroll` | The shows it recommends: the direct `podcast:remoteItem` children of the first `podcast:podroll`, in order (below) |

**People** are `name`, the element's text (title rules; without one the person is left
out), `role`, its `role` on one line with ASCII capitals made small (`host` when it is
missing or empty, as the namespace says), `link` from `href` and `imageUrl` from `img` (URLs).
The same person twice, all four alike, counts once.

**Funding** is `url` (URL; without one it is left out) and `text`, the element's text (title
rules). An address given twice counts once, with its first text.

**Recommended shows** are `feedUrl` (URL; without one there is nothing an app without a
directory of guids can open, so the show is left out) and `title` (title rules), which real
feeds rarely give. One whose `medium`, trimmed and with ASCII capitals made small, is
anything but `podcast` is left out. An address given twice counts once.

"Else" means: the first source whose value is not `null` after its rule.

### Items

Each item gets a **key**, the Drive contract's `episodeGuid`: the trimmed
`guid`, else the enclosure URL (if it passes the URL rule). An item without a
key is skipped as `no-key`; an item whose key an earlier item already has is
skipped as `duplicate-key`. Keys compare exactly, case included.

| Field | From |
| --- | --- |
| `key` | As above |
| `guid` | `guid`, trimmed (`null` if absent or empty) |
| `title` | `title`, else `itunes:title` (title rules) |
| `publishedAt` | `pubDate` (date) |
| `enclosure` | The **first** `enclosure` element: `url` (URL; if it fails, the whole enclosure is `null`, even if a later one is good), `type` (trimmed), `length` (enclosure length) |
| `durationSec` | `itunes:duration` (duration) |
| `season`, `episode` | `itunes:season`, `itunes:episode` (whole numbers) |
| `episodeType` | `itunes:episodeType` (keyword) |
| `explicit` | `itunes:explicit` (flag) |
| `link` | `link` (URL) |
| `imageUrl` | `itunes:image/@href` (URL) |
| `description` | `content:encoded`, else `description`, else `itunes:summary` |
| `chaptersUrl` | `podcast:chapters/@url` (URL) |
| `transcripts` | Every `podcast:transcript` whose `url` passes the URL rule, in order: `url`, `type`, `language`, `rel` (trimmed) |
| `people`, `funding` | As for the show, from the item's own elements. They stand in for the show's, which is the app's to do |

## The cases

`cases/manifest.json` lists them with what each covers. In brief:

| Case | What it pins down |
| --- | --- |
| `typical` | A clean feed as the big hosts write it, with the traps they all carry |
| `minimal` | Only a title and an enclosure |
| `podcasting-2` | `podcast:guid` in capitals, transcripts, chapters |
| `people-and-support` | People, support links and recommended shows, of a show and of its episodes |
| `namespace-variants` | Matching by URI: other prefixes, odd URIs, a look-alike prefix |
| `dates`, `durations` | Every form accepted or refused (33 and 23 items) |
| `keys` | guid or enclosure keys; both kinds of skipped item |
| `text` | Whitespace, double escaping, markup and comments in titles, fallbacks |
| `itunes-values` | Flags, keywords and numbers as spelled in the wild |
| `enclosures` | First enclosure only; lengths; odd and missing URLs |
| `channel-fallbacks` | Second sources for show fields; unknown values |
| `doctype-rss-091` | RSS 0.91 with an external DOCTYPE |
| `latin-1`, `windows-1252`, `shift-jis`, `no-declaration`, `bom-and-whitespace`, `utf-16` | Encodings and what comes before the XML |
| `crlf-line-endings`, `control-characters` | Line endings and stray control characters |
| `large` | 400 items in order |
| `error-*` | Eleven ways to fail, and which error each gives |

## The survey behind the cases

On 2026-12-19, 37 real feeds (`live-feeds.json`) were downloaded and examined:
one or two shows per hosting service from Apple's top charts in eight
countries (Megaphone, Anchor, Simplecast, Omny, Acast, Podigee, Audiomeans,
Spreaker, the BBC, ABC, NPR, NHK and more), plus long-running and self-hosted
feeds. Together: 29,165 items. Every feed was well-formed. What they do:

| Pattern | Feeds (of 37) | Items |
| --- | --- | --- |
| `<image>` with its own `<title>` inside the channel | 30 | |
| CDATA sections | 32 | |
| `itunes:image` on items | 34 | 24,502 |
| `itunes:title` beside `title` | 21 | 15,193 |
| `content:encoded` beside `description` | 20 | 15,233 |
| Titles with newlines or runs of spaces inside | 19 | 168 |
| Titles padded with whitespace | 17 | 643 |
| `atom:link` before `link` | 16 | |
| `itunes:new-feed-url` | 15 | |
| `podcast:guid` | 8 | |
| Enclosure length `0` | 7 | 3,875 |
| `podcast:transcript` | 6 | 1,562 |
| Enclosures over plain `http` | 3 | 897 |
| No XML declaration | 2 | |
| `podcast:chapters` | 2 | 301 |
| `podcast:person` (roles `host`, `Host`, `guest`, `co-host`) | 4 | 1,201 people |
| `podcast:funding`, on shows and on items | 4 | 87 links |
| `podcast:podroll`, no `title` on any of the shows in it | 2 | 85 shows |
| Duplicate guids | 1 | 4 |
| Titles escaped twice | 1 | 3 |
| Legacy `podcast` namespace URI | 1 | |
| Description as escaped HTML | 1 | |

Dates: all RFC 822; 320 items with a one-digit day; zones `+HHMM`/`-HHMM`,
`GMT`, `EDT`, `PST`, `EST`, `PDT`; no wrong weekdays. Durations: `SSS`
(10,256), `HH:MM:SS` (8,826), `MM:SS` (4,055), `H:MM:SS` (3,978), `SSS` under
100 (45), minutes above 99 (8). `itunes:explicit` was written `false`, `no`,
`yes`, `true`, `No`, `clean` and `False`. Enclosure types: `audio/mpeg`, the
non-standard `audio/mp3` (173) and `audio/x-m4a`. 5,921 items had no `link`.

Some cases cover patterns this survey did not find but that occur in older
feeds and on smaller hosts: Latin-1 and Windows-1252 encodings, blank lines
before the declaration, items without a guid, undefined entities such as
`&nbsp;`, HTML error pages served in place of a feed, and ISO 8601 dates. The
live check is how such patterns, and new ones, are found in real feeds.

## Using the corpus from an app

The parser test reads `cases/manifest.json`, and for each case reads the feed
file's bytes with the case's `feedUrl` as the followed address, writes the
result in canonical form and compares it with the expected file. If
`live/manifest.json` exists, the same test runs over the live copies as well
(and is skipped otherwise, as in CI).

## The live check

```bash
cd tools && uv run sonic-tools -v feeds live
```

It downloads every feed in `live-feeds.json` into `fixtures/feeds/live/`
(git-ignored, about 150 MB), writes the reference reader's output beside each
and a `manifest.json` in the corpus format, and writes `report.md`: per feed,
the items read and skipped and how many lack a date, duration, enclosure or
title, plus samples of every date or duration the reader could not use. A
sample there is a quirk the synthetic cases do not cover yet. `--only <text>`
checks just the feeds whose name contains the text. The command fails only if
the reader crashes, which is a bug; unreachable feeds are reported.

## Adding a case

1. Write `cases/<name>.xml` with invented content, and a comment saying what
   it covers and where the pattern was seen.
2. Add it to `cases/manifest.json` with `feedUrl`
   `https://feeds.example.com/<name>.xml`.
3. Produce the expected output and read it through:
   `uv run sonic-tools feeds read ../fixtures/feeds/cases/<name>.xml --feed-url https://feeds.example.com/<name>.xml > ../fixtures/feeds/cases/<name>.json`
4. Add hand-written assertions for its point to `tools/tests/test_feed_corpus.py`.
5. If a rule changed, change this README and both apps' parsers with it.
