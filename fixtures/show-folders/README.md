# Folders for shows

A folder is a name on each show in it (`folder` in `schema/subscriptions.schema.json`)
and nothing else: it exists while a show carries it, so there are no empty folders,
and renaming one changes every show in it. `cases.json` holds the cases. The phone
(`:core:model`, `ShowFolder`) and the Mac (`SonicModel`, `ShowFolder`) run them all.

## The rules

1. **A name as it is kept.** White space (Unicode's `White_Space`) goes from both
   ends and each run inside becomes one space. What is left has 1 to 200 code
   points, the contract's limit; otherwise it is no name (null).
2. **A name that is typed joins the folder it reads as.** Where a folder with
   exactly that name is there, it is that one. Otherwise the first, by code point,
   that reads the same: equal once folded as a library search folds text
   (`fixtures/library-search`: marks, case, apostrophes and dashes) and split into
   words. A name that folds to nothing ("-") reads as no other. With no such
   folder, the typed name is a new one.

Without the second rule a phone's "news" and a Mac's "News" would be two folders.

A case gives what was `typed`, the names of the folders `existing`, and the
`folder` the show gets, or null when nothing usable was typed.
