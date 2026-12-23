# Listening stats

How the stats page adds up the stretches of listening that `history-<year>.json` holds.
`cases.json` holds the cases. The phone (`:core:model`, `ListeningStats`) and the Mac
(the same name in `SonicModel`) run them all.

## The rules

1. A stretch belongs to the day it **started** on, in the time zone the device is in now,
   as in `fixtures/listening-days`. Its time is the time spent listening, whatever the speed.
2. The stats are of one **period**: the week, the month or the year that the day `on` is in,
   or all time. `firstWeekday` says where a week starts (1 is Monday, 7 is Sunday), which
   each device takes from its region.
3. `bars` divide the period: a week and a month by day, a year by month, all time by year
   (from the first year with anything to the one `on` is in). Every part is there, those with
   nothing and those still to come too, so the bars keep their places.
4. An episode counts once however often it was heard: `episodes` are those heard in the
   period, `finished` those whose end was reached in it.
5. `shows` are ranked by the time spent on them, the most first; for equal times by show id.
6. `hasEarlier` says whether anything was heard before the period.
