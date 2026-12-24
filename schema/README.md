# The Drive file contract

Sonic's two apps share no code. What they share is this folder: the format of
the files they keep in the owner's Google Drive, the rules for reading,
writing and merging them, and fixtures that both apps' tests run. If an app
and this folder disagree, the app is wrong.

`tools/` holds a reference implementation in Python (`sonic-tools`) that is
tested against every fixture here, so the fixtures themselves are checked in
CI. The apps do not use it.

## Layout

```
schema/
├── README.md                  # this file: the rules in prose
├── common.schema.json         # shared definitions: ids, timestamps, markers, header
├── envelope.schema.json       # the least any version satisfies; used to spot newer files
├── subscriptions.schema.json
├── saved.schema.json
├── progress.schema.json
├── history.schema.json        # for history-<year>.json
├── playlists.schema.json      # also the format of playlist import files
├── bookmarks.schema.json
├── digests.schema.json       # what Sonic on the Mac made of episodes
├── transcripts.schema.json   # for transcripts-<key>.json, one episode each
└── fixtures/
    ├── files/                 # valid, invalid and newer files, listed in manifest.json
    ├── canonical/             # input → exact canonical bytes, listed in manifest.json
    ├── merge/                 # local + remote → merged result, listed in manifest.json
    └── ids/                   # feed URL (+ podcast:guid) → show id; episode → name of its transcripts file
```

The schemas use JSON Schema draft 2020-12. Their `$id`s sit under
`https://sonic.invalid/schema/`, a reserved domain: they are names, not URLs
to fetch. Load every `*.schema.json` in this folder into the validator's
registry and the relative `$ref`s resolve.

## The files

All live in one `Sonic` folder in the owner's Drive.

| File | Records | Keyed by | Removal markers |
| --- | --- | --- | --- |
| `subscriptions.json` | `podcasts`: followed shows, folder, per-show defaults | `id` | `removed` |
| `saved.json` | `episodes`: saved episodes | `podcastId` + `episodeGuid` | `removed` |
| `progress.json` | `episodes`: played state and resume position | `podcastId` + `episodeGuid` | `removed` |
| `history-<year>.json` | `entries`: stretches of listening, one file per UTC year | `id` | none: add-only |
| `playlists.json` | `playlists`: manual playlists, items in play order | `id` | `removed` |
| `bookmarks.json` | `bookmarks`: moments in episodes, with notes | `id` | `removed` |
| `digests.json` | `digests`: what Sonic made of episodes by listening to them | `podcastId` + `episodeGuid` | `removed` |
| `transcripts-<key>.json` | `episodes`: one episode's transcript, made by Sonic | `podcastId` + `episodeGuid` | always empty |

A show's `settings.skipChapters` came later than the rest of its settings (December
2026). An app from before it keeps it, as any field it does not know.

`bookmarks.json`, `digests.json` and the transcripts came later than the others (December 2026). A file whose name an
app does not know is no concern of its: it neither reads, changes nor removes it, so
a new kind of file does not raise `schemaVersion`.

Every file starts with the same header:

```json
{
  "generatedBy": "sonic-android/0.1.0",
  "schemaVersion": 1,
  "updatedAt": "2026-12-18T18:03:00.000Z",
  …
}
```

`generatedBy` and `updatedAt` describe the last write. They are not data:
merging ignores them, and each writer sets its own.

### Digests and transcripts

The Mac listens to an episode and writes down a summary, chapters and where the ads are (a
*digest*), and a transcript when the publisher gives none. Other devices use them; none but a
Mac makes them. How an app uses a digest is in `fixtures/digests/README.md`.

- A digest is keyed, merged and removed like any other record. It carries `audioMs`, the length
  of the audio it was made from: its times are places in audio of that length only.
- An hour of transcript is some 60 KB, so each has a file of its own and is **not part of a
  sync's merges**. `hasTranscript` in the digest says that there is one. A device downloads it
  when somebody opens it, and keeps it until the digest changes.
- The file's name is `transcripts-`, the first 32 hex digits of the SHA-256 of the `podcastId`, a
  line feed and the `episodeGuid` in UTF-8, and `.json` (`fixtures/ids/transcript-file.json`).
- Only the device that made a transcript writes its file. One that has fetched it never sends it
  back, since its copy may be the older. The file is written before the digest that names it, and
  goes to the bin once the merged `digests.json` has a removal marker for the episode.

## Common rules

**Show id.** The feed's `<podcast:guid>` when it holds a UUID, lowercased.
Otherwise the id the [podcast:guid spec][guid] would assign: the UUIDv5, in the
namespace `ead4c236-bf58-58c6-a2c6-a6b28d128cb6`, of the feed URL with
surrounding whitespace, the scheme (`https://`) and every trailing `/`
removed. Nothing else is changed: case, `www.`, ports and query strings stay.
The id is fixed when a show is first followed and survives a feed moving.
Vectors: `fixtures/ids/podcast-id.json`.

**Episode key.** `podcastId` plus `episodeGuid`: the item's `<guid>`, trimmed;
when an item has none, its enclosure URL. Compared exactly, case included.
These are the feed reader's `key` (`fixtures/feeds/README.md`).

**URLs** are absolute `http` or `https` URLs, scheme in any case (feeds write
`HTTPS://` too), with no whitespace: the feed reader's URL rule, so any URL a
feed yields can be stored.

**Timestamps.** Readers accept any RFC 3339 date-time (`Z` or an offset, any
number of fractional digits). Writers emit UTC, `Z`, exactly three fractional
digits: `2026-12-18T18:03:00.000Z`. Times are compared at millisecond
precision; finer digits are dropped (truncated, not rounded) on read.

**Unknown fields.** Readers ignore fields they do not know, at any level, and
writers keep them, so an older app never strips what a newer one wrote. An app
therefore stores each record's unknown fields (as raw JSON) next to the parsed
record, and the file's unknown top-level fields as well.

**Versions.** `schemaVersion` is 1. Adding an optional field keeps the version;
removing a field, changing its meaning or adding a required one raises it.

**Numbers.** As in RFC 8785, every number is an IEEE 754 double, which is how
Kotlin and Swift read JSON. An integer literal (no fraction, no exponent) that
no double holds exactly, such as 2⁵³ + 1, makes the file invalid at the rules
layer, because platforms would read different values. Where the schema says
"integer", any number with no fractional part qualifies (`1.0` and `1e2` are
integers, as JSON Schema defines it).

**Required collections.** Every array the schema names is always written, even
when empty.

## Reading a file

Apply the checks in this order. `fixtures/files/manifest.json` gives each
fixture's expected outcome and, for invalid ones, the `layer` that rejects it.

1. **Syntax.** Strict UTF-8 JSON (RFC 8259): no byte-order mark, no `NaN` or
   `Infinity`, no number with a fraction or exponent too large for a double
   (`1E400`, which some parsers read as infinity), no string or key with a
   lone surrogate escape (`"\ud800"`, which cannot be written as UTF-8), and
   no object with the same key twice (platforms disagree on which copy wins,
   so the contract rejects it). An empty or truncated file fails here.
2. **Envelope.** `envelope.schema.json`: an object with an integer
   `schemaVersion` of 1 or more. A version above the app's is **newer**: show an
   "update Sonic" banner and neither apply nor overwrite the file.
3. **Schema.** The file's own schema. Patterns match the whole string, as in
   ECMA-262: `$` is the end of the string, so a value with a trailing newline
   fails. (Python's `re` lets `$` match before a final newline and Java's
   before any line terminator; the reference validator and the apps both
   apply the ECMA rule.) `maxLength` and `minLength` count code points, not
   UTF-16 units.
4. **Rules** that a schema cannot express:
   - every number is exactly representable as a double;
   - every known timestamp is a real moment within years 1 to 9999 in UTC
     (`2026-02-30T…` matches the pattern but is no date);
   - no key appears twice among the records, or twice among the markers;
   - no key is both a record and a marker;
   - no episode appears twice in one playlist;
   - every history entry's `startedAt` falls in the file's `year` (UTC), and
     `year` matches the file name.

A file that fails 1, 3 or 4 is **invalid**: it is not applied. The app offers
to rebuild it from its local database, and replaces it only after the owner
confirms.

## Canonical form

Two devices holding the same data write the same bytes. The writer:

- writes UTF-8 without a byte-order mark, `\n` line endings and a final `\n`;
- indents by two spaces, one member or element per line, with `": "` after
  each key; empty arrays and objects are `[]` and `{}`;
- sorts object keys, at every level, by Unicode code point;
- escapes strings as RFC 8785 does: `"` `\` and U+0000–U+001F only, using
  `\b \f \n \r \t` where they exist and lowercase `\u00xx` otherwise; `/`,
  DEL, U+2028 and all non-ASCII characters are written as themselves;
- writes numbers as RFC 8785 (ECMAScript `Number.prototype.toString`) does:
  `2`, not `2.0`; `1.5`, not `1.50`; `1e-7`; `1e+21`; the shortest digits that
  read back to the same double;
- writes known timestamp fields in the canonical timestamp form;
- sorts records and markers:

| Array | Order |
| --- | --- |
| `podcasts`, `playlists`, `bookmarks`, id markers | `id` |
| `episodes` (saved, progress, transcripts), `digests`, episode markers | `podcastId`, then `episodeGuid` |
| history `entries` | `startedAt` (canonical form), then `id` |
| playlist `items` | not sorted: play order |
| a show's `skipChapters` | not sorted: the order they were added in |
| a digest's `points`, `chapters` and `ads`, a transcript's `paragraphs` | not sorted: the episode's order |
| arrays inside unknown fields | not sorted |

"By code point" is the same order as comparing the strings' UTF-8 bytes,
unsigned. `fixtures/canonical/` holds the cases: reading each `*.input.json`
and writing it back must give the matching `*.json` byte for byte.

## Merging

Sync is download, merge, upload. The merge takes the device's own data
(**local**; none if it holds nothing of that kind), Drive's file (**remote**;
none if missing), the current time and a mode (`sync`, or `first-connect` the
first time a device connects to a folder). Both inputs have passed the
reading checks first. It yields the merged file, whether Drive's copy needs
replacing, and sometimes a guard.

**Keyed files** (subscriptions, saved, progress, playlists, bookmarks, digests). For every key,
the candidates are the local record, the remote record, the local marker and
the remote marker, where present. The winner is:

1. the one with the latest time: `changedAt` for a record, `removedAt` for a
   marker;
2. on equal times, a marker before a record;
3. still equal, the one whose canonical text (the record written alone by the
   canonical writer) is greater, comparing UTF-8 bytes.

The whole record wins: fields are never merged one by one. A playlist is one
record, items and order included, and so is a bookmark with its note. The winning
record keeps its unknown fields.

**Markers expire** 90 days after `removedAt`: a winning marker whose
`removedAt` is earlier than *now − 90 days* is dropped, and the key disappears
with it. A device offline for longer than that may bring a removed item back.

**First connect** removes nothing. Where a marker would win but a record
exists on either side, the newest record wins instead and its `changedAt` is
set to *now*, so the other device also keeps it at its next sync.

**History** is add-only: the result is the union of both sides' entries by
`id`. (Entries never change. If two ever share an id, the one with the greater
canonical text is kept, as a deterministic fallback.)

**Unknown top-level fields** are taken from the remote file, or from the local
data when there is no remote file.

**Upload** when there is no remote file, or when the merged file differs from
the remote one once both are in canonical form without `updatedAt` and
`generatedBy`. A merge never uploads just to refresh the header.

**Guard.** If a device followed at least one show and the merged
`subscriptions.json` would leave it with none, the app shows what would be
removed and applies the result only after the owner confirms
(`confirm-empty-library`).

`fixtures/merge/` holds the cases, each with `local`, `remote`, `now`, `mode`
and the expected `document`, `uploadNeeded` and `guard`. Compare documents in
canonical form. In `sync` mode the merged records do not depend on which side
is local, so two devices converge whichever syncs first.

## Using the fixtures from an app

Each app's test suite reads the fixtures straight from this folder (both
builds run inside the repository) and checks, for every case:

- `files/`: the outcome and the layer of every fixture; for valid fixtures
  marked `canonical`, that parsing and writing back gives the same bytes;
- `canonical/`: that parsing each input and writing it gives the expected bytes;
- `merge/`: that its merge gives the expected document, upload flag and guard;
- `ids/`: that its show-id function gives every vector's id.

### Traps for implementers

- **String order.** Sort and compare by UTF-8 bytes or code points. Kotlin's
  `String.compareTo` compares UTF-16 units, which puts characters above U+FFFF
  before U+E000–U+FFFF. Swift's `String` `<` compares by Unicode canonical
  equivalence, so it treats a precomposed `é` and `e` + U+0301 as equal.
  Neither is what the contract means; `fixtures/canonical/episodes-order`
  catches both.
- **Library JSON writers** do not produce canonical form by default: Swift's
  `JSONEncoder` escapes `/` and formats doubles its own way, and kotlinx
  serialization keeps a number's original text in `JsonPrimitive`. Write the
  canonical form with a small writer of your own and test it on the fixtures.
- **Unknown fields** must survive a round trip through the local database.

## Changing the contract

1. Change the schema and this README together.
2. Add or update fixtures, including at least one case that fails without the
   change.
3. Update the reference implementation in `tools/` until `uv run pytest`
   passes.
4. Raise `schemaVersion` if the change is not purely additive.
5. Update both apps in the same piece of work.

`sonic-tools validate --canonical <file>` checks a file against all of this;
`sonic-tools format --write <file>` rewrites one in canonical form.

[guid]: https://github.com/Podcastindex-org/podcast-namespace/blob/main/docs/tags/guid.md
