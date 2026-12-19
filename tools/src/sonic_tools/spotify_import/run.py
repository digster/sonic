"""The import itself: Spotify library in, matched feeds and episodes out.

1. Read the followed shows and find each one's feed in the directory.
2. Read the saved episodes. For each show they come from, use the feed found
   in step 1, or search the directory (a saved episode's show need not be
   followed), then fetch the feed once and match the episodes to its items.

Network access goes through the objects passed in, so tests run it offline.
"""

from __future__ import annotations

import logging
from collections.abc import Callable
from dataclasses import dataclass

from sonic_tools.spotify_import.directory import ItunesDirectory
from sonic_tools.spotify_import.feeds import Feed, FeedError
from sonic_tools.spotify_import.matching import ShowMatch, match_episode, match_show
from sonic_tools.spotify_import.output import (
    ImportResult,
    MatchedEpisode,
    UnmatchedEpisode,
)
from sonic_tools.spotify_import.spotify import SpotifyClient, SpotifyEpisode, SpotifyShow

log = logging.getLogger(__name__)


@dataclass(frozen=True)
class Options:
    shows: bool = True
    episodes: bool = True


def _find_feed(directory: ItunesDirectory, show: SpotifyShow) -> ShowMatch | None:
    match = match_show(show, directory.search(show.name))
    if match is None:
        log.info("no feed found for %r", show.name)
    else:
        log.info("%r -> %s (%.2f)", show.name, match.result.feed_url, match.score)
    return match


def _import_shows(
    spotify: SpotifyClient,
    directory: ItunesDirectory,
    result: ImportResult,
    progress: Callable[[str], None],
) -> dict[str, ShowMatch | None]:
    """Step 1: find a feed for every followed show. Returns matches by show id."""
    found: dict[str, ShowMatch | None] = {}
    shows = spotify.saved_shows()
    for index, show in enumerate(shows, 1):
        progress(f"show {index}/{len(shows)}: {show.name}")
        match = found[show.id] = _find_feed(directory, show)
        if match:
            result.shows.append(match)
        else:
            result.unmatched_shows.append(show)
    return found


def _match_show_episodes(
    episodes: list[SpotifyEpisode],
    match: ShowMatch | None,
    fetch_feed: Callable[[str], Feed],
) -> tuple[list[MatchedEpisode], list[UnmatchedEpisode]]:
    """Step 2 for one show: fetch its feed once and match its saved episodes."""
    if match is None:
        return [], [UnmatchedEpisode(e, "show has no public feed") for e in episodes]
    try:
        feed = fetch_feed(match.result.feed_url)
    except FeedError as error:
        log.warning("%s", error)
        return [], [UnmatchedEpisode(e, "feed could not be read") for e in episodes]
    hits: list[MatchedEpisode] = []
    misses: list[UnmatchedEpisode] = []
    for episode in episodes:
        item = match_episode(episode, feed.items)
        if item is None:
            misses.append(UnmatchedEpisode(episode, "not in the feed any more"))
        else:
            hits.append(MatchedEpisode(episode, feed, item))
    return hits, misses


def run_import(
    spotify: SpotifyClient,
    directory: ItunesDirectory,
    fetch_feed: Callable[[str], Feed],
    options: Options | None = None,
    progress: Callable[[str], None] = lambda _message: None,
) -> ImportResult:
    options = options or Options()
    result = ImportResult()
    feeds_by_show = _import_shows(spotify, directory, result, progress) if options.shows else {}
    if not options.episodes:
        return result

    saved = spotify.saved_episodes()
    by_show: dict[str, list[SpotifyEpisode]] = {}
    for episode in saved:
        by_show.setdefault(episode.show.id, []).append(episode)

    matched: dict[str, MatchedEpisode] = {}  # Spotify episode id -> match
    misses: dict[str, UnmatchedEpisode] = {}
    for index, (show_id, episodes) in enumerate(by_show.items(), 1):
        show = episodes[0].show
        progress(f"saved episodes, show {index}/{len(by_show)}: {show.name}")
        # A saved episode's show need not be followed: search for it then.
        match = feeds_by_show[show_id] if show_id in feeds_by_show else _find_feed(directory, show)
        hits, show_misses = _match_show_episodes(episodes, match, fetch_feed)
        matched.update((hit.episode.id, hit) for hit in hits)
        misses.update((miss.episode.id, miss) for miss in show_misses)

    # Keep Spotify's order (most recently saved first) in both lists.
    result.episodes = [matched[e.id] for e in saved if e.id in matched]
    result.unmatched_episodes = [misses[e.id] for e in saved if e.id in misses]
    return result
