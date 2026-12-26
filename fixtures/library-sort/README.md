# Sorting the library

The order that the shows and the playlists are listed in: the Mac's sidebar, and
Library's Shows and Playlists on the phone. `cases.json` holds the cases. The phone
(`:core:model`, `LibrarySort`) and the Mac (`SonicModel`, `LibrarySort`) run them all.

## The rules

1. **Four orders.** `recents` (the one to begin with) goes by when something was last
   used, `added` by when it came into the library, `updated` by when it last had something
   new, `alphabetical` by its name.
2. **Following is a use too.** `recents` takes the later of `usedAt` and `addedAt`, so a
   show followed a minute ago is at the top and not below everything ever played.
3. **Each order has a way round of its own**: the latest first, and A to Z. `reversed`
   turns it. Choosing the order that is already chosen turns it round; choosing another
   starts with that one's own way.
4. **What has no date comes last**, whichever way round. `updated` has no other date to
   fall back on: a show without episodes is last, however lately it was followed.
5. **Of the same date, by name** from A to Z, whichever way round; of the same name, by id
   (code points), so the order never changes by itself.

Names are compared as the system does it for people (`localizedStandardCompare`, a
`Collator`), whatever their case. The two differ in small things, such as numbers in a
name, so the cases keep to names that both put in one order.

## What the apps fill in

| | `addedAt` | `usedAt` | `updatedAt` |
| --- | --- | --- | --- |
| A show | when it was followed (`subscribedAt`) | when an episode of it was last begun, by the listening history | when the latest episode in its feed came out, or was first seen if it has no date |
| A playlist | when it was made (`createdAt`, which an old one can lack) | the same for the episodes in it, or its last change (`changedAt`) if that is later | its last change (`changedAt`) |
| A folder | the latest of its shows | the latest of its shows | the latest of its shows |

A show's own `changedAt` is not when it was updated: it stamps what syncs, such as the
folder the show is in. An episode that has left its feed does not count either, as on Home.

Folders and the shows that are in none are one list, sorted together; the shows in a folder
are sorted the same way.

A stretch of listening is only in the history once it has ended, so the episode that began
to play last counts from the moment it did. History syncs, so what was heard on one device
counts on the other. The chosen order is each device's own and does not sync.

A case gives the `items`, the `order` and whether it is `reversed`, and the ids as `sorted`.
An item without `updatedAt` has none.
