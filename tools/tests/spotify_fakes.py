"""A small Spotify library, directory and set of feeds, offline, for the session and TUI tests.

Four shows cover each way a review can go:

* Curious Minds: followed, found in the directory, its saved episode matches.
* Night Owls: followed; the directory only has "Night Owl Radio", too far
  from the name to take unasked, though the owner knows it is the show.
* Spotify Exclusive: followed, nothing in the directory; the owner pastes a
  feed address for it.
* Podnews: not followed, but an episode of it is saved.
"""

from __future__ import annotations

from datetime import UTC, date, datetime

from sonic_tools.spotify_import.directory import DirectoryShow
from sonic_tools.spotify_import.feeds import Feed, FeedError, FeedItem
from sonic_tools.spotify_import.spotify import SpotifyEpisode, SpotifyShow


def show(sid: str, name: str, publisher: str | None = "Example Media") -> SpotifyShow:
    return SpotifyShow(sid, name, publisher, f"https://open.spotify.com/show/{sid}")


def episode(eid: str, name: str, released: date, of: SpotifyShow) -> SpotifyEpisode:
    return SpotifyEpisode(
        eid, name, released, 1_800_000, of, f"https://open.spotify.com/episode/{eid}"
    )


def item(guid: str, title: str, published: date) -> FeedItem:
    when = datetime(published.year, published.month, published.day, 6, tzinfo=UTC)
    return FeedItem(guid, title, when, f"https://media.example.com/{guid}.mp3", 1800)


CURIOUS = show("s-curious", "Curious Minds")
NIGHT = show("s-night", "Night Owls", publisher="Owl Audio")
EXCLUSIVE = show("s-exclusive", "Spotify Exclusive")
PODNEWS = show("s-podnews", "Podnews", publisher="Podnews LLC")

EPISODES = [
    episode("e-paperclip", "A short history of the paper clip", date(2026, 12, 4), CURIOUS),
    episode("e-roundup", "Weekly roundup", date(2026, 12, 15), PODNEWS),
    episode("e-moths", "Moths at midnight", date(2026, 12, 10), NIGHT),
    episode("e-talk", "Exclusive talk", date(2026, 12, 12), EXCLUSIVE),
    episode("e-old", "An old one", date(2019, 1, 1), CURIOUS),
]

DIRECTORY = {
    "Curious Minds": [
        DirectoryShow(10, "Curious Minds", "Example Media", "https://feeds.example.com/cm.xml")
    ],
    "Night Owls": [
        DirectoryShow(30, "Night Owl Radio", "Owl Audio", "https://feeds.example.com/owl.xml"),
        DirectoryShow(
            31, "Owls of the Night Shift", "Other", "https://feeds.example.com/shift.xml"
        ),
    ],
    "Night Owl Radio Owl Audio": [
        DirectoryShow(30, "Night Owl Radio", "Owl Audio", "https://feeds.example.com/owl.xml")
    ],
    "Podnews": [DirectoryShow(20, "Podnews", "Podnews LLC", "https://podnews.net/rss")],
}

FEEDS = {
    "https://feeds.example.com/cm.xml": Feed(
        "https://feeds.example.com/cm.xml",
        "Curious Minds",
        "917393e3-1b1e-5cef-ace4-edaa54e1f810",
        [item("cm-212", "A short history of the paper clip", date(2026, 12, 4))],
    ),
    "https://feeds.example.com/owl.xml": Feed(
        "https://feeds.example.com/owl.xml",
        "Night Owl Radio",
        None,
        [item("owl-9", "Moths at midnight", date(2026, 12, 10))],
    ),
    "https://exclusive.example.org/feed": Feed(
        "https://exclusive.example.org/feed",
        "Spotify Exclusive (public feed)",
        None,
        [item("ex-1", "Exclusive talk", date(2026, 12, 12))],
    ),
    "https://podnews.net/rss": Feed(
        "https://podnews.net/rss",
        "Podnews",
        None,
        [item("pn-1", "Weekly roundup", date(2026, 12, 15))],
    ),
}


class FakeLibrary:
    def __init__(
        self, shows: list[SpotifyShow] | None = None, episodes: list[SpotifyEpisode] | None = None
    ) -> None:
        self.shows = [CURIOUS, NIGHT, EXCLUSIVE] if shows is None else shows
        self.episodes = EPISODES if episodes is None else episodes

    def saved_shows(self) -> list[SpotifyShow]:
        return list(self.shows)

    def saved_episodes(self) -> list[SpotifyEpisode]:
        return list(self.episodes)


class FakeDirectory:
    def __init__(self) -> None:
        self.searches: list[str] = []

    def search(self, term: str, limit: int = 10) -> list[DirectoryShow]:
        self.searches.append(term)
        return list(DIRECTORY.get(term, []))[:limit]


class FakeFeeds:
    """``fetch_feed``: the feeds above, a FeedError for anything else."""

    def __init__(self) -> None:
        self.fetched: list[str] = []

    def __call__(self, url: str) -> Feed:
        self.fetched.append(url)
        if url not in FEEDS:
            raise FeedError(f"{url}: not a feed")
        return FEEDS[url]
