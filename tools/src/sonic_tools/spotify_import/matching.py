"""Matching Spotify shows to directory results, and saved episodes to feed items.

All functions here are pure, so the rules are easy to test and to tune. A
wrong match is worse than none (the owner would follow the wrong show), so
the thresholds are strict and everything unmatched is reported instead.

These rules are a contract: ``fixtures/spotify-import/README.md`` states them,
and the Mac app's import passes the same cases.
"""

from __future__ import annotations

import re
import unicodedata
from dataclasses import dataclass
from datetime import date
from difflib import SequenceMatcher
from enum import StrEnum

from sonic_tools.spotify_import.directory import DirectoryShow
from sonic_tools.spotify_import.feeds import FeedItem
from sonic_tools.spotify_import.spotify import SpotifyEpisode, SpotifyShow

#: Below this title similarity a show is not considered a match at all.
SHOW_THRESHOLD = 0.85
#: A show whose title is close but not the same must be by a publisher at least this similar.
PUBLISHER_THRESHOLD = 0.5
#: Episode titles must be at least this similar.
EPISODE_THRESHOLD = 0.9
#: How far a feed's date may be from Spotify's release date, in days.
EXACT_TITLE_DAYS = 7
FUZZY_TITLE_DAYS = 2


#: Letters whose small form is not how they compare: sharp s, and the sigma that ends words.
_SMALL_LETTERS = {"\u00df": "ss", "\u1e9e": "ss", "\u03c2": "\u03c3"}


def normalise(text: str) -> str:
    """Fold a title for comparison: case, accents, punctuation and spacing.

    Case goes letter by letter, not with ``str.casefold``: the platforms'
    libraries have no common equivalent of it, but all have a letter's small form.
    """
    text = unicodedata.normalize("NFKD", text)
    letters = (c for c in text if not unicodedata.combining(c))
    text = "".join(_SMALL_LETTERS.get(c) or c.lower() for c in letters)
    text = text.replace("&", " and ")
    # Whatever is no letter, number or underscore parts words, white space included.
    return re.sub(r"\W+", " ", text).strip(" ").removeprefix("the ")


def similarity(a: str, b: str) -> float:
    """1.0 for equal titles after folding; otherwise a ratio between 0 and 1."""
    left, right = normalise(a), normalise(b)
    if not left or not right:
        return 0.0
    if left == right:
        return 1.0
    # autojunk would leave frequent letters out of titles past 200 characters.
    return SequenceMatcher(None, left, right, autojunk=False).ratio()


def _numbers(text: str) -> list[str]:
    """The numbers in a title, in order, without leading zeros (ASCII digits only)."""
    return [digits.lstrip("0") for digits in re.findall(r"[0-9]+", normalise(text))]


def _same_numbers(a: str, b: str) -> bool:
    """Whether two titles can be one episode's, going by their numbers.

    "Part 1" and "Part 2" are nearly the same text and never the same episode.
    A title without numbers may have lost them ("#412: …"), so it agrees with any.
    """
    left, right = _numbers(a), _numbers(b)
    return not left or not right or left == right


class FeedSource(StrEnum):
    """How a show's feed was chosen; the report says so beside each match."""

    #: The best directory result, close enough to take without asking.
    DIRECTORY = "directory"
    #: A directory result the owner picked while reviewing.
    PICKED = "picked"
    #: A feed address the owner pasted.
    PASTED = "pasted"


@dataclass(frozen=True)
class ShowMatch:
    show: SpotifyShow
    result: DirectoryShow
    #: Title similarity, plus up to 0.1 for a matching publisher.
    score: float
    source: FeedSource = FeedSource.DIRECTORY


def _scores(show: SpotifyShow, candidate: DirectoryShow) -> tuple[float, float]:
    """(title similarity, overall score) of one directory result."""
    title_score = similarity(show.name, candidate.title)
    score = title_score
    if show.publisher and candidate.author:
        score += 0.1 * similarity(show.publisher, candidate.author)
    return title_score, round(score, 3)


def _may_be(show: SpotifyShow, candidate: DirectoryShow) -> bool:
    """Whether a result is close enough to take unasked.

    The same title is. A close one is unless both publishers are known and
    differ: a few letters may be all that parts two shows.
    """
    title_score = similarity(show.name, candidate.title)
    if title_score < SHOW_THRESHOLD:
        return False
    known = normalise(show.publisher or "") and normalise(candidate.author)
    return (
        title_score == 1.0
        or not known
        or similarity(show.publisher or "", candidate.author) >= PUBLISHER_THRESHOLD
    )


def is_confident(match: ShowMatch) -> bool:
    """Whether the match is close enough to have been taken unasked."""
    return _may_be(match.show, match.result)


def rank_candidates(show: SpotifyShow, candidates: list[DirectoryShow]) -> list[ShowMatch]:
    """Every directory result for a show, best first, including weak ones.

    For a review: the owner may know that a result below the threshold is the
    right show after all. Equal scores keep the directory's order.
    """
    ranked = [ShowMatch(show, candidate, _scores(show, candidate)[1]) for candidate in candidates]
    return sorted(ranked, key=lambda match: -match.score)


def match_show(show: SpotifyShow, candidates: list[DirectoryShow]) -> ShowMatch | None:
    """The best directory result for a Spotify show, if one is close enough.

    The title must be similar, and one that is not the same needs a publisher
    that agrees (:func:`_may_be`). A matching publisher adds weight, so two shows
    with the same title resolve to the one from the right publisher.
    """
    best: ShowMatch | None = None
    for candidate in candidates:
        if not _may_be(show, candidate):
            continue
        score = _scores(show, candidate)[1]
        if best is None or score > best.score:
            best = ShowMatch(show, candidate, score)
    return best


def _days_apart(item: FeedItem, released: date | None) -> int | None:
    if item.published is None or released is None:
        return None
    return abs((item.published.date() - released).days)


def match_episode(episode: SpotifyEpisode, items: list[FeedItem]) -> FeedItem | None:
    """The feed item for a saved Spotify episode, by title and date.

    Accepted: an exact title (after folding) within a week of the release
    date, or a near-identical title with the same numbers within two days. An
    exact title beats a near one whatever their dates: a daily show's titles
    may differ by a digit. Then the closest date wins, then the closer title.

    When the release date is unknown, only an exact title that occurs once in
    the feed is accepted.
    """
    accepted: list[tuple[bool, int, float, FeedItem]] = []
    for item in items:
        score = similarity(episode.name, item.title)
        near = score < 1.0
        if score < EPISODE_THRESHOLD or (near and not _same_numbers(episode.name, item.title)):
            continue
        apart = _days_apart(item, episode.release_date)
        if apart is None:
            # One side has no date: only an exact title may stand on its own,
            # and it ranks as the furthest acceptable date.
            if not near:
                accepted.append((near, EXACT_TITLE_DAYS, -score, item))
            continue
        if apart <= (FUZZY_TITLE_DAYS if near else EXACT_TITLE_DAYS):
            accepted.append((near, apart, -score, item))
    if not accepted:
        return None
    if episode.release_date is None:
        # Without a date to tell them apart, an exact title must be unique.
        return accepted[0][3] if len(accepted) == 1 else None
    return min(accepted, key=lambda entry: entry[:3])[3]
