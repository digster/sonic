"""Matching Spotify shows to directory results, and saved episodes to feed items.

All functions here are pure, so the rules are easy to test and to tune. A
wrong match is worse than none (the owner would follow the wrong show), so
the thresholds are strict and everything unmatched is reported instead.
"""

from __future__ import annotations

import re
import unicodedata
from dataclasses import dataclass
from datetime import date
from difflib import SequenceMatcher

from sonic_tools.spotify_import.directory import DirectoryShow
from sonic_tools.spotify_import.feeds import FeedItem
from sonic_tools.spotify_import.spotify import SpotifyEpisode, SpotifyShow

#: Below this title similarity a show is not considered a match at all.
SHOW_THRESHOLD = 0.85
#: Episode titles must be at least this similar.
EPISODE_THRESHOLD = 0.9
#: How far a feed's date may be from Spotify's release date, in days.
EXACT_TITLE_DAYS = 7
FUZZY_TITLE_DAYS = 2


def normalise(text: str) -> str:
    """Fold a title for comparison: case, accents, punctuation and spacing."""
    text = unicodedata.normalize("NFKD", text)
    text = "".join(c for c in text if not unicodedata.combining(c)).casefold()
    text = text.replace("&", " and ")
    text = re.sub(r"[^\w\s]", " ", text)
    text = re.sub(r"\s+", " ", text).strip()
    return text.removeprefix("the ")


def similarity(a: str, b: str) -> float:
    """1.0 for equal titles after folding; otherwise a ratio between 0 and 1."""
    left, right = normalise(a), normalise(b)
    if not left or not right:
        return 0.0
    if left == right:
        return 1.0
    return SequenceMatcher(None, left, right).ratio()


@dataclass(frozen=True)
class ShowMatch:
    show: SpotifyShow
    result: DirectoryShow
    score: float


def match_show(show: SpotifyShow, candidates: list[DirectoryShow]) -> ShowMatch | None:
    """The best directory result for a Spotify show, if one is close enough.

    The title must be similar; a matching publisher adds weight, so two shows
    with the same title resolve to the one from the right publisher.
    """
    best: ShowMatch | None = None
    for candidate in candidates:
        title_score = similarity(show.name, candidate.title)
        if title_score < SHOW_THRESHOLD:
            continue
        score = title_score
        if show.publisher and candidate.author:
            score += 0.1 * similarity(show.publisher, candidate.author)
        if best is None or score > best.score:
            best = ShowMatch(show, candidate, round(score, 3))
    return best


def _days_apart(item: FeedItem, released: date | None) -> int | None:
    if item.published is None or released is None:
        return None
    return abs((item.published.date() - released).days)


def match_episode(episode: SpotifyEpisode, items: list[FeedItem]) -> FeedItem | None:
    """The feed item for a saved Spotify episode, by title and date.

    Accepted: an exact title (after folding) within a week of the release
    date, or a near-identical title within two days. When the release date is
    unknown, only an exact title that occurs once in the feed is accepted.
    Among several, the closest date wins.
    """
    accepted: list[tuple[int, float, FeedItem]] = []
    for item in items:
        score = similarity(episode.name, item.title)
        if score < EPISODE_THRESHOLD:
            continue
        exact = score == 1.0
        apart = _days_apart(item, episode.release_date)
        if apart is None:
            # One side has no date: only an exact title may stand on its own,
            # and it ranks as the furthest acceptable date.
            if exact:
                accepted.append((EXACT_TITLE_DAYS, -score, item))
            continue
        if apart <= (EXACT_TITLE_DAYS if exact else FUZZY_TITLE_DAYS):
            accepted.append((apart, -score, item))
    if not accepted:
        return None
    if episode.release_date is None:
        # Without a date to tell them apart, an exact title must be unique.
        return accepted[0][2] if len(accepted) == 1 else None
    return min(accepted, key=lambda entry: (entry[0], entry[1]))[2]
