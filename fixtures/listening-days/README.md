# Listening history by day

How the History page makes days out of the stretches of listening that
`history-<year>.json` holds. `cases.json` holds the cases. The phone
(`:core:model`, `ListeningDays`) and the Mac (`SonicModel`, `ListeningDays`) run
them all.

## The rules

1. A stretch belongs to the day it **started** on, in the time zone the device is
   in now. One that runs past midnight stays whole, on the day it started.
2. An episode is listed once a day, however many stretches it was heard in and on
   whichever device: with the seconds of all of them, the time the **last** one
   started, and finished if any of them reached the end. On another day it is
   listed again.
3. Days come newest first. Within a day, the episode started last comes first; for
   equal times, by show id, then by episode key, by code point.
4. Only the latest stretches are read at first. When there are `more` before them,
   the oldest day may be missing some, and its total would be wrong, so that day is
   left out, unless it is the only one.

A case gives the `timeZone`, whether there are `more` stretches before these, and
the `stretches` (in no order: two devices wrote them). `days` is what comes of them.
