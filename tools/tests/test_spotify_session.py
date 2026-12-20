"""The import session: what a review can change, and what then gets written."""

from __future__ import annotations

from datetime import UTC, datetime
from pathlib import Path

import pytest

from sonic_tools import canonical
from sonic_tools.spotify_import.feeds import FeedError
from sonic_tools.spotify_import.matching import FeedSource, is_confident
from sonic_tools.spotify_import.output import OPML_FILE, PLAYLIST_FILE, REPORT_FILE, write_outputs
from sonic_tools.spotify_import.session import (
    FEED_UNREADABLE,
    NO_FEED,
    NO_FEED_CHOSEN,
    NOT_IN_FEED,
    ImportSession,
    Options,
)
from tests.spotify_fakes import (
    CURIOUS,
    EXCLUSIVE,
    NIGHT,
    PODNEWS,
    FakeDirectory,
    FakeFeeds,
    FakeLibrary,
)

NOW = datetime(2026, 12, 19, 10, 0, tzinfo=UTC)


def session(**kwargs: object) -> tuple[ImportSession, FakeDirectory, FakeFeeds]:
    directory, feeds = FakeDirectory(), FakeFeeds()
    s = ImportSession(FakeLibrary(), directory, feeds, **kwargs)  # type: ignore[arg-type]
    s.load_library()
    s.run_all()
    return s, directory, feeds


def test_the_batch_run_takes_close_matches_and_keeps_weak_ones_to_offer() -> None:
    s, directory, feeds = session()
    # Followed shows first, then the show a saved episode comes from.
    assert list(s.shows) == [CURIOUS.id, NIGHT.id, EXCLUSIVE.id, PODNEWS.id]
    assert s.shows[CURIOUS.id].chosen is not None
    assert s.shows[CURIOUS.id].chosen.source is FeedSource.DIRECTORY
    assert s.shows[PODNEWS.id].followed is False

    night = s.shows[NIGHT.id]
    assert night.chosen is None  # "Night Owl Radio" is too far from "Night Owls" to take unasked
    assert [c.result.title for c in night.candidates] == [
        "Night Owl Radio",
        "Owls of the Night Shift",
    ]
    assert not is_confident(night.candidates[0])

    assert s.episodes["e-paperclip"].item is not None
    assert s.episodes["e-old"].reason == NOT_IN_FEED
    assert s.episodes["e-moths"].reason == NO_FEED
    assert s.episodes["e-talk"].reason == NO_FEED
    # Each directory term asked once, each feed fetched once.
    assert sorted(directory.searches) == sorted(
        ["Curious Minds", "Night Owls", "Spotify Exclusive", "Podnews"]
    )
    assert sorted(feeds.fetched) == ["https://feeds.example.com/cm.xml", "https://podnews.net/rss"]


def test_picking_a_weak_candidate_uses_it_and_rematches_its_saved_episodes() -> None:
    s, _, _ = session()
    s.choose(NIGHT.id, s.shows[NIGHT.id].candidates[0])
    chosen = s.shows[NIGHT.id].chosen
    assert chosen is not None
    assert chosen.source is FeedSource.PICKED
    assert chosen.result.feed_url == "https://feeds.example.com/owl.xml"
    assert s.episodes["e-moths"].item is not None
    assert s.episodes["e-moths"].item.guid == "owl-9"
    assert s.episodes["e-moths"].reason is None


def test_a_new_search_offers_its_results_without_choosing() -> None:
    s, directory, _ = session()
    found = s.search_again(NIGHT.id, "Night Owl Radio Owl Audio")
    assert [m.result.title for m in found] == ["Night Owl Radio"]
    assert s.shows[NIGHT.id].candidates == found
    assert s.shows[NIGHT.id].chosen is None
    assert directory.searches[-1] == "Night Owl Radio Owl Audio"


def test_a_pasted_feed_is_used_and_a_bad_one_changes_nothing() -> None:
    s, _, _ = session()
    with pytest.raises(FeedError):
        s.use_feed_url(EXCLUSIVE.id, "https://example.org/not-a-feed")
    assert s.shows[EXCLUSIVE.id].chosen is None

    # A bare address gets https://, as the apps do.
    s.use_feed_url(EXCLUSIVE.id, "exclusive.example.org/feed")
    chosen = s.shows[EXCLUSIVE.id].chosen
    assert chosen is not None
    assert chosen.source is FeedSource.PASTED
    assert chosen.result.title == "Spotify Exclusive (public feed)"
    assert s.episodes["e-talk"].item is not None


def test_choosing_no_feed_says_so_for_its_episodes() -> None:
    s, _, _ = session()
    s.choose(CURIOUS.id, None)
    assert s.shows[CURIOUS.id].chosen is None
    assert s.episodes["e-paperclip"].reason == NO_FEED_CHOSEN
    assert CURIOUS in s.result().unmatched_shows


def test_an_unreadable_feed_is_reported_for_its_episodes() -> None:
    s, _, _ = session()
    entry = s.shows[NIGHT.id]
    # A directory result whose feed cannot be read.
    s.choose(NIGHT.id, entry.candidates[1])
    assert s.episodes["e-moths"].reason == FEED_UNREADABLE


def test_left_out_shows_and_episodes_are_reported_not_written(tmp_path: Path) -> None:
    s, _, _ = session()
    s.choose(NIGHT.id, s.shows[NIGHT.id].candidates[0])
    s.use_feed_url(EXCLUSIVE.id, "https://exclusive.example.org/feed")
    s.set_show_included(CURIOUS.id, False)
    s.set_episode_included("e-roundup", False)

    result = s.result()
    assert [m.show.name for m in result.shows] == ["Night Owls", "Spotify Exclusive"]
    assert result.excluded_shows == [CURIOUS]
    assert result.unmatched_shows == []
    # A left-out show's saved episodes still go into the playlist: two separate choices.
    assert [m.episode.id for m in result.episodes] == ["e-paperclip", "e-moths", "e-talk"]
    assert [e.id for e in result.excluded_episodes] == ["e-roundup"]
    assert [(u.episode.id, u.reason) for u in result.unmatched_episodes] == [("e-old", NOT_IN_FEED)]

    write_outputs(result, tmp_path, NOW, playlist="Saved on Spotify")
    playlist = canonical.loads((tmp_path / PLAYLIST_FILE).read_bytes())["playlists"][0]
    assert playlist["name"] == "Saved on Spotify"
    opml = (tmp_path / OPML_FILE).read_text(encoding="utf-8")
    assert "owl.xml" in opml
    assert "exclusive.example.org/feed" in opml
    assert "cm.xml" not in opml
    report = (tmp_path / REPORT_FILE).read_text(encoding="utf-8")
    assert "## Shows you left out\n\n- Curious Minds" in report
    assert "## Saved episodes you left out\n\n- Podnews: Weekly roundup" in report
    assert "| Night Owls | https://feeds.example.com/owl.xml |" in report
    assert ", picked |" in report
    assert "| Spotify Exclusive | https://exclusive.example.org/feed | pasted |" in report


def test_options_skip_either_half_of_the_library() -> None:
    s, directory, _ = session(options=Options(episodes=False))
    assert s.episodes == {}
    assert PODNEWS.id not in s.shows
    assert "Podnews" not in directory.searches

    s, _, _ = session(options=Options(shows=False))
    assert all(not entry.followed for entry in s.shows.values())
    assert s.result().shows == []
