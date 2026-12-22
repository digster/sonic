"""Every case in fixtures/spotify-import, which the Mac app's import passes too.

The expected values were produced by the reference and reviewed. The last tests
restate, by hand, what the most important cases are for, so a wrong expected
value fails here instead of being copied into the app.
"""

from __future__ import annotations

import json
from datetime import date, datetime

import pytest

from sonic_tools import canonical
from sonic_tools.paths import repo_root
from sonic_tools.spotify_import.directory import DirectoryShow
from sonic_tools.spotify_import.feeds import FeedItem
from sonic_tools.spotify_import.matching import (
    match_episode,
    match_show,
    normalise,
    rank_candidates,
    similarity,
)
from sonic_tools.spotify_import.spotify import SpotifyEpisode, SpotifyShow, read_library_page

ROOT = repo_root() / "fixtures" / "spotify-import"
LIBRARY = ROOT / "library"


def load(name: str) -> dict:
    return json.loads((ROOT / name).read_text(encoding="utf-8"))


TITLES = load("titles.json")
SHOW_CASES = load("shows.json")["cases"]
EPISODE_CASES = load("episodes.json")["cases"]
PAGE_CASES = load("library/manifest.json")["cases"]


def named(cases: list[dict]) -> dict[str, dict]:
    return {case["name"]: case for case in cases}


# --------------------------------------------------------------------------- every case


@pytest.mark.parametrize("case", TITLES["folded"], ids=lambda c: repr(c["text"]))
def test_folded_title(case: dict) -> None:
    assert normalise(case["text"]) == case["folded"]


@pytest.mark.parametrize("case", TITLES["similarity"], ids=lambda c: c["covers"])
def test_similarity(case: dict) -> None:
    assert similarity(case["a"], case["b"]) == pytest.approx(case["similarity"], abs=1e-12)


@pytest.mark.parametrize("case", SHOW_CASES, ids=lambda c: c["name"])
def test_show(case: dict) -> None:
    show = SpotifyShow("s", case["show"]["name"], case["show"]["publisher"], None)
    results = [
        DirectoryShow(index, raw["title"] or "", raw["author"] or "", f"https://f/{index}")
        for index, raw in enumerate(case["results"])
    ]
    ranked = [
        {"result": match.result.itunes_id, "score": match.score}
        for match in rank_candidates(show, results)
    ]
    assert ranked == case["ranked"]
    taken = match_show(show, results)
    assert (taken.result.itunes_id if taken else None) == case["taken"]


@pytest.mark.parametrize("case", EPISODE_CASES, ids=lambda c: c["name"])
def test_episode(case: dict) -> None:
    released = case["episode"]["releaseDate"]
    episode = SpotifyEpisode(
        "e",
        case["episode"]["title"],
        date.fromisoformat(released) if released else None,
        SpotifyShow("s", "Show", None, None),
        None,
    )
    items = [
        FeedItem(
            guid=str(index),
            title=raw["title"] or "",
            published=datetime.fromisoformat(raw["publishedAt"]) if raw["publishedAt"] else None,
            enclosure_url=None,
            duration_sec=None,
        )
        for index, raw in enumerate(case["items"])
    ]
    found = match_episode(episode, items)
    assert (int(found.guid) if found else None) == case["match"]


@pytest.mark.parametrize("case", PAGE_CASES, ids=lambda c: c["name"])
def test_library_page(case: dict) -> None:
    data = (LIBRARY / case["response"]).read_bytes()
    want = (LIBRARY / case["expected"]).read_text(encoding="utf-8")
    assert canonical.dumps(read_library_page(data, case["kind"])) == want


def test_every_case_file_is_listed() -> None:
    listed = {c["response"] for c in PAGE_CASES} | {c["expected"] for c in PAGE_CASES}
    assert listed == {p.name for p in LIBRARY.iterdir() if p.name != "manifest.json"}


# --------------------------------------------------------------------------- restated by hand


def test_shows_by_hand() -> None:
    cases = named(SHOW_CASES)
    assert cases["right-publisher"]["taken"] == 1
    assert cases["too-far"]["taken"] is None
    # Ranked first by its publisher's tenth, but its name alone is too far off.
    lifted = cases["publisher-never-lifts"]
    assert lifted["ranked"][0]["result"] == 0
    assert lifted["taken"] == 1
    assert cases["threshold"]["taken"] == 1  # 34 of 40 letters: 0.85
    # Close names whose score is past the threshold, refused for their publisher alone.
    other = cases["near-name-other-publisher"]
    assert similarity(other["show"]["name"], other["results"][0]["title"]) > 0.85
    assert other["taken"] is None
    passed_over = cases["near-name-publisher-written-otherwise"]
    assert [r["result"] for r in passed_over["ranked"]] == [0, 1]
    assert passed_over["taken"] == 1
    assert [r["score"] for r in cases["rounding"]["ranked"]] == [0.938, 0.812]


def test_episodes_by_hand() -> None:
    cases = named(EPISODE_CASES)
    assert cases["exact-beats-near"]["match"] == 1
    assert cases["daily-show"]["match"] == 1
    assert cases["other-number"]["match"] is None
    assert cases["week-late"]["match"] == 0
    assert cases["over-a-week"]["match"] is None
    assert cases["no-release-date-twice"]["match"] is None


def test_pages_by_hand() -> None:
    def expected(name: str) -> dict:
        return load(f"library/{name}.expected.json")

    assert [s["name"] for s in expected("shows")["shows"]] == ["Copper Hour", "Tidepool Minutes"]
    assert [e["id"] for e in expected("episodes-left-out")["episodes"]] == ["e5"]
    days = {e["id"]: e["releaseDate"] for e in expected("episodes-dates")["episodes"]}
    assert {eid for eid, day in days.items() if day} == {"d1", "d4"}
    # A token must never follow a next page off Spotify's API.
    assert expected("next-elsewhere") == {"error": "not-page"}
