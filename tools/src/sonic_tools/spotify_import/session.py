"""The import as a session the owner can steer: what the review screen works on.

A batch run takes every best match as it comes (``run_import`` does exactly
that, through a session). A review needs more, and the session keeps it:

* every directory result for each show, best first, weak ones included, so
  the owner can pick the right show when the best guess is wrong;
* which feed each show uses and how it was chosen (taken, picked, pasted);
* which followed shows go into the OPML and which saved episodes go into the
  playlist, since the owner may leave any of them out.

Changing a show's feed matches its saved episodes again. Nothing here draws
or prints: the TUI and the plain command both drive a session, and tests
drive it with fakes. The TUI calls it from worker threads, so every method
that reads or changes the state holds one lock.
"""

from __future__ import annotations

import logging
import threading
from collections.abc import Callable
from dataclasses import dataclass, field
from typing import Protocol

from sonic_tools.spotify_import.directory import DirectoryShow
from sonic_tools.spotify_import.feeds import Feed, FeedError, FeedItem
from sonic_tools.spotify_import.matching import (
    FeedSource,
    ShowMatch,
    match_episode,
    match_show,
    rank_candidates,
)
from sonic_tools.spotify_import.output import ImportResult, MatchedEpisode, UnmatchedEpisode
from sonic_tools.spotify_import.spotify import SpotifyEpisode, SpotifyShow

log = logging.getLogger(__name__)

#: Why a saved episode is not in the playlist (also the report's wording).
NO_FEED = "show has no public feed"
NO_FEED_CHOSEN = "no feed chosen for its show"
FEED_UNREADABLE = "feed could not be read"
NOT_IN_FEED = "not in the feed any more"


class Library(Protocol):
    """The Spotify library: ``SpotifyClient``, or a fake in tests."""

    def saved_shows(self) -> list[SpotifyShow]: ...

    def saved_episodes(self) -> list[SpotifyEpisode]: ...


class Directory(Protocol):
    """A podcast directory: ``ItunesDirectory``, or a fake in tests."""

    def search(self, term: str, limit: int = 10) -> list[DirectoryShow]: ...


@dataclass(frozen=True)
class Options:
    shows: bool = True
    episodes: bool = True


@dataclass
class ShowEntry:
    """One show in the import: followed, or only the source of saved episodes."""

    show: SpotifyShow
    #: Followed on Spotify, so it goes into the OPML (when [included]).
    followed: bool
    #: Every directory result for it, best first; empty until searched.
    candidates: list[ShowMatch] = field(default_factory=list)
    #: The feed in use, if any.
    chosen: ShowMatch | None = None
    #: The owner said there is no feed for it (``choose(id, None)``).
    cleared: bool = False
    searched: bool = False
    #: Followed shows only: whether it goes into the OPML.
    included: bool = True
    #: Spotify ids of its saved episodes, in Spotify's order.
    episode_ids: list[str] = field(default_factory=list)


@dataclass
class EpisodeEntry:
    """One saved episode and where it stands."""

    episode: SpotifyEpisode
    feed: Feed | None = None
    item: FeedItem | None = None
    #: Why it is unmatched, once matching has run.
    reason: str | None = None
    #: Whether it goes into the playlist (when matched).
    included: bool = True

    @property
    def matched(self) -> bool:
        return self.item is not None


class ImportSession:
    def __init__(
        self,
        library: Library,
        directory: Directory,
        fetch_feed: Callable[[str], Feed],
        options: Options | None = None,
    ) -> None:
        self._library = library
        self._directory = directory
        self._fetch_feed = fetch_feed
        self.options = options or Options()
        self._lock = threading.RLock()
        #: Followed shows first (Spotify's order), then shows that only have saved episodes.
        self.shows: dict[str, ShowEntry] = {}
        #: Saved episodes, most recently saved first (Spotify's order).
        self.episodes: dict[str, EpisodeEntry] = {}
        # Feeds fetched this session, by address: each is read once.
        self._feeds: dict[str, Feed | FeedError] = {}

    # --- Reading the library -------------------------------------------------

    def load_library(self) -> None:
        """Reads the followed shows and the saved episodes from Spotify."""
        followed = self._library.saved_shows() if self.options.shows else []
        saved = self._library.saved_episodes() if self.options.episodes else []
        with self._lock:
            self.shows = {show.id: ShowEntry(show, followed=True) for show in followed}
            self.episodes = {}
            for episode in saved:
                self.episodes[episode.id] = EpisodeEntry(episode)
                # A saved episode's show need not be followed.
                entry = self.shows.setdefault(
                    episode.show.id, ShowEntry(episode.show, followed=False)
                )
                entry.episode_ids.append(episode.id)

    def shows_needing_feeds(self) -> list[ShowEntry]:
        """Shows a feed must be found for: every followed one, and the rest with episodes."""
        with self._lock:
            return [e for e in self.shows.values() if e.followed or e.episode_ids]

    # --- Finding feeds -------------------------------------------------------

    def find_feed(self, show_id: str) -> ShowEntry:
        """Searches the directory by the show's name and takes the best close match."""
        with self._lock:
            entry = self.shows[show_id]
        results = self._directory.search(entry.show.name)  # network: outside the lock
        with self._lock:
            entry.candidates = rank_candidates(entry.show, results)
            entry.chosen = match_show(entry.show, results)
            entry.cleared = False
            entry.searched = True
            if entry.chosen is None:
                log.info("no feed found for %r", entry.show.name)
            else:
                log.info(
                    "%r -> %s (%.2f)",
                    entry.show.name,
                    entry.chosen.result.feed_url,
                    entry.chosen.score,
                )
            return entry

    def search_again(self, show_id: str, term: str) -> list[ShowMatch]:
        """Directory results for other words; offered to pick from, nothing is chosen."""
        with self._lock:
            show = self.shows[show_id].show
        results = self._directory.search(term)
        with self._lock:
            self.shows[show_id].candidates = rank_candidates(show, results)
            return list(self.shows[show_id].candidates)

    def choose(self, show_id: str, match: ShowMatch | None) -> ShowEntry:
        """Uses a directory result the owner picked, or none at all; rematches episodes."""
        with self._lock:
            entry = self.shows[show_id]
            if match is None:
                entry.chosen, entry.cleared = None, True
                log.info("%r: no feed, by choice", entry.show.name)
            else:
                entry.chosen = ShowMatch(entry.show, match.result, match.score, FeedSource.PICKED)
                entry.cleared = False
                log.info("%r: picked %s", entry.show.name, match.result.feed_url)
        self.match_episodes(show_id)
        return entry

    def use_feed_url(self, show_id: str, url: str) -> ShowEntry:
        """Uses a pasted feed address. Raises ``FeedError`` if it is not a readable feed."""
        url = url.strip()
        if not url.lower().startswith(("http://", "https://")):
            url = "https://" + url
        feed = self._feed(url)
        if isinstance(feed, FeedError):
            raise feed
        with self._lock:
            entry = self.shows[show_id]
            result = DirectoryShow(
                itunes_id=0, title=feed.title or entry.show.name, author="", feed_url=feed.url
            )
            entry.chosen = ShowMatch(entry.show, result, 1.0, FeedSource.PASTED)
            entry.cleared = False
            log.info("%r: pasted %s", entry.show.name, feed.url)
        self.match_episodes(show_id)
        return entry

    # --- Matching saved episodes ---------------------------------------------

    def _feed(self, url: str) -> Feed | FeedError:
        with self._lock:
            if url in self._feeds:
                return self._feeds[url]
        try:
            feed: Feed | FeedError = self._fetch_feed(url)
        except FeedError as error:
            log.warning("%s", error)
            feed = error
        with self._lock:
            self._feeds[url] = feed
        return feed

    def match_episodes(self, show_id: str) -> None:
        """Matches a show's saved episodes to the items of its chosen feed."""
        with self._lock:
            entry = self.shows[show_id]
            episodes = [self.episodes[eid] for eid in entry.episode_ids]
            chosen = entry.chosen
            if not episodes:
                return
            if chosen is None:
                reason = NO_FEED_CHOSEN if entry.cleared else NO_FEED
                for episode in episodes:
                    episode.feed, episode.item, episode.reason = None, None, reason
                return
        feed = self._feed(chosen.result.feed_url)  # network: outside the lock
        with self._lock:
            for episode in episodes:
                if isinstance(feed, FeedError):
                    episode.feed, episode.item, episode.reason = None, None, FEED_UNREADABLE
                    continue
                item = match_episode(episode.episode, feed.items)
                episode.feed, episode.item = feed, item
                episode.reason = None if item else NOT_IN_FEED

    # --- The owner's choices -------------------------------------------------

    def set_show_included(self, show_id: str, included: bool) -> None:
        with self._lock:
            self.shows[show_id].included = included

    def set_episode_included(self, episode_id: str, included: bool) -> None:
        with self._lock:
            self.episodes[episode_id].included = included

    # --- The whole run, and the result ---------------------------------------

    def run_all(self, progress: Callable[[str], None] = lambda _message: None) -> None:
        """Finds every feed, then matches every saved episode: the batch run."""
        shows = self.shows_needing_feeds()
        for index, entry in enumerate(shows, 1):
            progress(f"show {index}/{len(shows)}: {entry.show.name}")
            self.find_feed(entry.show.id)
        with_episodes = [entry for entry in shows if entry.episode_ids]
        for index, entry in enumerate(with_episodes, 1):
            progress(f"saved episodes, show {index}/{len(with_episodes)}: {entry.show.name}")
            self.match_episodes(entry.show.id)

    def followed(self) -> list[ShowEntry]:
        with self._lock:
            return [e for e in self.shows.values() if e.followed]

    def result(self) -> ImportResult:
        """What to write: included shows and episodes, and everything else for the report."""
        result = ImportResult()
        with self._lock:
            for entry in self.shows.values():
                if not entry.followed:
                    continue
                if not entry.included:
                    result.excluded_shows.append(entry.show)
                elif entry.chosen is not None:
                    result.shows.append(entry.chosen)
                else:
                    result.unmatched_shows.append(entry.show)
            for episode in self.episodes.values():
                if episode.item is not None and episode.feed is not None:
                    if episode.included:
                        result.episodes.append(
                            MatchedEpisode(episode.episode, episode.feed, episode.item)
                        )
                    else:
                        result.excluded_episodes.append(episode.episode)
                else:
                    reason = episode.reason or "not matched yet"
                    result.unmatched_episodes.append(UnmatchedEpisode(episode.episode, reason))
        return result
