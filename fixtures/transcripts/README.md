# Transcripts

How both apps read the transcripts that feeds name (`podcast:transcript`; the feed
reader lists them, `fixtures/feeds/README.md`). `choice.json` holds the cases for
which file is read, `cases.json` those for what is in it. The phone (`:core:data`,
`TranscriptReader`) and the Mac (`SonicLibrary`, `TranscriptReader`) run them all.
The files in the cases are made up; their shapes are those of real ones (below).

## Which file

An item can name several. The kind comes from the `type` (without parameters, any
case), or for a type that is not listed from the address's extension:

1. `text/vtt` (`.vtt`)
2. `application/srt`, `application/x-subrip`, `text/srt` (`.srt`)
3. `application/json` (`.json`)
4. `text/html` (`.html`, `.htm`)
5. `text/plain` (`.txt`)
6. anything else

The first in this order is read, and of several of one kind the first in the feed.
Caption files come before JSON because they hold the same words in a tenth of the
bytes: hosts write JSON word by word.

## What is in it

The text is UTF-8, without a byte-order mark. **What it is, is told by what it
holds**, not by its type, which is often wrong. Without white space around it:

1. it starts with `WEBVTT`: **cues**;
2. it starts with `{` or `[`, and is JSON (read as strictly as the Drive files are):
   **JSON**;
3. it has a line that is a cue's timing: **cues**;
4. it starts with `<`: **HTML**;
5. otherwise: **plain text**.

A *time* is `h:mm:ss` or `m:ss`, with up to three digits after a `.` or `,`; `5.5` s
is 5,500 ms. Lines end with `\n`, `\r\n` or `\r`. White space is Unicode's, and is
collapsed in every text. A text with nothing left is dropped. Each kind gives *units*,
a text with maybe a start and a speaker:

- **Cues.** A timing is a line of two times with `-->` between them, and maybe
  settings after them. A cue's text is the lines after it up to an empty one or the
  next timing. All else (numbers, headers, notes, styles) is left out. A `<v Name>` tag
  gives the speaker. Tags are removed: `<`, then a letter, a digit or `/`, up to `>`.
- **JSON.** A list of segments, or an object with one in `segments`. A segment's text
  is its `body`, else its `text`; its start, in seconds, its `startTime`, else its
  `start`; its speaker its `speaker`. One without a text is left out.
- **HTML.** The text of each block. `<cite>` holds the speaker and `<time>` the start of
  the text that comes next. Headings, scripts, styles, the `<head>` and comments are
  left out. `<br>` is a space; inline tags are nothing.
- **Plain text.** Blocks parted by empty lines or, when there are none, single lines.
  A line that is only a time, in brackets or not, is the start of the text after it.

In cues, HTML and plain text, `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&apos;`, `&nbsp;`,
`&lsquo;`, `&rsquo;`, `&ldquo;`, `&rdquo;`, `&ndash;`, `&mdash;`, `&hellip;` and
numeric references are the characters they stand for. Others stay as written.

## Who speaks

1. A speaker's name loses a colon at its end.
2. A unit without a speaker may start with one: a name, a colon, then white space or
   the end (that name then speaks what follows). A name has one to four words and at most 40 code points; its first word starts with a
   capital, the others with a capital or a digit. It is taken for a speaker only when
   two units or more start with it, so "Remember: be kind" stays as it is.
3. A unit still without a speaker is by the one before it.

## Paragraphs

Captions are cut to fit a screen, so they are put together for reading. A unit joins
the paragraph before it, unless

- either has no start, or their speakers differ;
- the paragraph has 200 code points or more and ends a sentence: with `.`, `!`, `?` or
  `…`, and maybe closing quotes or brackets after it;
- it has 600 or more.

Texts are joined by a space, or by nothing before `, . ! ? ; : …`. A paragraph starts
where its first unit does. A file without a paragraph is no transcript (null).

## Real files

Seven of the 37 surveyed feeds (`fixtures/feeds/README.md`) name transcripts
(December 2026). What their files do: speakers as `<v>` tags (Omny, Buzzsprout) or as
prefixes in VTT too (Podigee, Descript), and named only when they change; JSON word by
word (Buzzsprout, 1 MB for an hour) or as a bare list with `start` and `text`
(Podigee); plain text with a line of time over each block (Omny); hours of one digit;
SRT sent as `text/plain` and VTT as `application/octet-stream`.
