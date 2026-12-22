# Bookmarks: their order, and as Markdown

How both apps list bookmarks, and what exporting them writes. What a bookmark *is*
is the Drive contract's (`schema/bookmarks.schema.json`). `cases.json` holds the
cases. The phone (`:core:model`, `BookmarkedEpisodes`) and the Mac (`SonicModel`,
`BookmarkedEpisodes`) run them all.

## The order

1. Bookmarks are listed by episode. The episode with the bookmark made last comes
   first; for equal times, by show id, then by episode key, by code point.
2. Within an episode they go from its start to its end; at one second, the one made
   first comes first, then by id.

## The Markdown

```markdown
# Bookmarks

## A short history of the paper clip

Curious Minds · 2026-12-04

- **12:34** The bit about wire
- **1:02:03**
```

3. A first heading, then one for each episode, each followed by the show's name and
   the date the episode came out (in the device's time zone), joined by " · ". What
   is not known is left out, the line with it when neither is. An episode without a
   title is "Untitled episode".
4. Each bookmark is an item: its moment in bold (`m:ss`, or `h:mm:ss` from an hour
   on), a space, and its note, or the moment alone.
5. A note is the owner's own Markdown and is written as it is. Its lines after the
   first are indented by two spaces, so they stay in the item, except empty ones;
   `\r\n` and `\r` are line breaks too.
6. Titles are not Markdown: white space in them is collapsed, and a backslash goes
   before each of `` \ ` * _ [ ] < > # ~ ``.
7. Blocks are parted by one empty line, and the file ends with a line break.

A case gives the `timeZone` and the `bookmarks` in no order; `order` is their ids as
listed, and `markdown` the file, line by line.
