# Architecture

**Status: nothing is implemented yet.** This file documents the architecture
that exists in the code, so it stays a stub until the first component lands.
The proposed design lives in the "Architecture" chapter of
[docs/plan.html](docs/plan.html).

## Intended shape (to be replaced by what is actually built)

- Two native apps with no shared code: `apps/apple` (Swift/SwiftUI) and
  `apps/android` (Kotlin/Compose).
- No backend. Each app fetches RSS feeds and audio directly and keeps all data
  in a local database.
- One shared store, and no other: a private `Sonic` folder in the owner's
  Google Drive, read and written by both apps. It holds a few JSON files
  (`subscriptions.json`, `saved.json`, `progress.json`, a `history-<year>.json`
  log, and `playlists.json`), merged record by record with the newest change
  winning and removals kept as markers; history entries are only ever added. There is
  no GitHub sync; it was planned at first and withdrawn on 2026-12-18.
- The contract between the apps is the JSON Schema and fixtures in `schema/`
  plus the feed corpus in `fixtures/feeds/`, enforced by tests on both sides.

## Planning document

- `docs/plan.html` is the plan and its only copy. It holds the plan and the
  feature comparison in one self-contained page: inline CSS, inline SVG
  diagrams, no script. There is no Markdown version.
- The same file is published, unchanged, as a Claude artifact so the owner can
  comment on it: <https://claude.ai/artifact/CktVSVHNHv1xJ8p4ET1DJX> (slug
  `5f353d4a-64b5-457f-89df-21bb1d69fba8`, private to the owner). The artifact
  serves the file as `index.html`.
- To change the plan: edit `docs/plan.html`, republish that file to the same
  artifact (in Claude Code, the artifact server's publish-from-files tool with
  the slug above and the live version as base), and commit the file in the same
  piece of work. Git and the artifact then never differ.
- Comments live on the artifact, not in git. A session reads them with the
  artifact comment tools. A change agreed in a comment is made in the file and
  republished.
- Page conventions: each chapter is a `<section>` whose `id` is its anchor in
  the contents list; requirement and decision rows carry ids such as `r1`
  and `d1`, and the numbers of withdrawn rows are not reused; colours and
  fonts are tokens in the `:root` block, and the light and dark palettes are
  kept in step; diagrams are hand-written inline SVG styled by the `dg-*`
  classes.
- The app mockups in the "Screens and design" chapter are HTML and CSS, not
  images: `mk-*` classes, coloured by the `--app-*` tokens (kept in step across
  the light and dark palettes, so the mockups follow the page theme), with
  icons referenced from the SVG sprite at the top of `<body>`. Inside a mockup
  only `div` and `span` are used and sizes are in px, so the prose rules do not
  reach in and the picture does not scale with the reader's text size. A
  settled decision uses `.pill[data-state="decided"]`; an answered fact uses
  `.checklist li.done`.
- Colour themes in the same chapter are `th-<name>-l` and `th-<name>-d`
  classes that re-point the `--app-*` tokens, so one mockup can be shown in any
  palette and mode. Detail variants are small modifier classes on a `.mk-crop`
  (for example `.mk-sq`, `.mk-rd`, `.mk-serif`, `.mk-glow`).

## Update rule

When a component is built, replace the matching bullet above with a section
describing the real structure: key files, data flow, and the commands needed to
build, test and debug it.
