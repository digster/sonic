# Sharing an episode

What is handed to another app when an episode is shared, by itself or at a moment.
`cases.json` holds the cases. The phone (`:core:model`, `SharedEpisode`) and the Mac
(the same name in `SonicModel`) run them all.

## The rules

1. The **text** is the episode's title, the show's name and, at a moment, its time
   ("12:34", as bookmarks write it), those that there are, joined by ` · `.
2. The **link** is the episode's page; without one the show's website; else there is none.
   Only an `http` or `https` address counts.
3. At a moment, `#t=754` (seconds) is added to the episode's page, the form the W3C's Media
   Fragments give it. Players that know it start there; any other page just opens. An
   address with a fragment of its own keeps it, and the show's website gets none.
4. The moment at the very start (0, or less) is none.
5. With neither text nor link there is nothing to share.

**The audio's and the feed's addresses are never shared**, though a browser would play the
audio from the moment: a private feed's (Patreon, Supercast and the like) hold the
listener's own key, and nothing tells for certain which ones do.
