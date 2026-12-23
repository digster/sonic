# Sharing a clip

Which stretch of an episode a clip has, and what its file is called. `cases.json` holds the
cases. The phone (`:core:model`, `Clip`) and the Mac (the same name in `SonicModel`) run them
all. Everything is in whole seconds.

## The rules

1. **Proposed** is what was just heard: the 30 seconds before the moment the button was
   pressed. With less than that before it, the first 30 seconds; an episode shorter than 30
   seconds, all of it. A moment past the end counts as the end.
2. A clip is at least 3 seconds long and at most 120, and lies within the episode. An episode
   shorter than 3 seconds is its own clip. The length may not be known (`null`): then nothing
   bounds the end.
3. **Moving** the start or the end puts it where it was asked to be, as far as the episode
   goes. The other end stays, unless the clip would get shorter or longer than it may: then it
   comes along, just as far as it has to.
4. **The file's name** is the episode's title and the clip's start, `Rye bread, slowly (12.34).m4a`:
   - `/ \ : * ? " < > |` and control characters become spaces, runs of white space one space;
   - white space and full stops at the start go (a file that begins with one is hidden), white
     space at the end too;
   - it is cut after 80 characters (Unicode code points), and white space left at the end goes;
   - with nothing left, or without a title, it is `Clip`.

On the phone the text that sharing the episode at the clip's start gives (`fixtures/sharing`)
goes with the clip, so whoever gets it can find the rest. The Mac hands over the file alone, which
holds the episode's title and the show's name; that is a choice, as macOS would take a text too.
