# Exporting the followed shows as OPML

What both apps write when the listener exports their subscriptions, a file every
podcast app can import. `cases.json` holds the cases. The phone (`:core:data`,
`Opml.write`) and the Mac (`SonicLibrary`, `OPML.write`) run them all, and both read
each file back with their own importer. The same library gives the same file from
either app, apart from its date.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<opml version="2.0">
  <head>
    <title>Sonic subscriptions</title>
    <dateCreated>Wed, 23 Dec 2026 18:05:09 GMT</dateCreated>
  </head>
  <body>
    <outline text="Science" title="Science">
      <outline type="rss" text="Curious Minds" title="Curious Minds" xmlUrl="https://example.com/minds.xml" htmlUrl="https://example.com/minds"/>
    </outline>
    <outline type="rss" text="Daily Bread" title="Daily Bread" xmlUrl="https://example.com/bread.xml"/>
  </body>
</opml>
```

## The rules

1. **One line for each element,** indented by two spaces a level, in UTF-8 without a
   byte order mark. The file ends with a line break. An empty `body` still has its two lines.
2. **The date** is when the file was made, as OPML wants it (RFC 822): in GMT, in
   English whatever the device speaks, with two digits for the day.
3. **Folders come first, then the shows that are in none.** A folder is an outline
   without an address that holds its shows. There are no folders inside folders.
4. **The order** of folders, and of shows wherever they are, is by their text folded as a
   library search folds it (`fixtures/library-search`), then by the text itself, then, for
   shows, by address; the last two by code point. The apps' own lists follow the language
   of the device, so they cannot be the rule.
5. **The text** of a show is its title, and its feed's address when it has none. It is
   written twice, as `text` (which OPML asks for) and `title` (which some apps read).
   `htmlUrl` is the show's website, left out when there is none.
6. **Titles and folder names** lose the characters XML 1.0 has no way to write (control
   characters, U+FFFE and U+FFFF, and halves of surrogate pairs), then have white space
   collapsed. What comes to nothing counts as missing: such a folder is none.
7. **Addresses** are written as they are kept, a private feed's with the listener's key in
   it: without the key the file would not bring the show back. The apps say so before
   they write the file.
8. `&`, `<`, `>` and `"` are written as `&amp;`, `&lt;`, `&gt;` and `&quot;`. Nothing else is.

A case gives the time the file was made, `madeAt` (milliseconds since 1970), the
`shows` in no order, and the file as `opml`, line by line.
