"""The finding-shows cases in fixtures/directory: every case, plus hand-written expectations.

The expected directory outputs were produced by the reference reader and
reviewed; the link and page cases were written by hand. The assertions below
restate, by hand, what the most important cases are for, so a wrong expected
value fails here instead of being copied into the apps.
"""

from __future__ import annotations

import json
from typing import Any

import httpx
import pytest
import respx

from sonic_tools import canonical
from sonic_tools.discovery import (
    classify,
    collapse,
    normalise_feed_address,
    read_directory,
    read_spotify_page,
    trim,
)
from sonic_tools.paths import repo_root
from sonic_tools.spotify_import.directory import SEARCH_URL, DirectoryError, ItunesDirectory

ROOT = repo_root() / "fixtures" / "directory"
ITUNES = ROOT / "itunes"
SPOTIFY = ROOT / "spotify"
ITUNES_CASES = json.loads((ITUNES / "manifest.json").read_text(encoding="utf-8"))["cases"]
LINK_CASES = json.loads((ROOT / "links.json").read_text(encoding="utf-8"))["cases"]
PAGE_CASES = json.loads((SPOTIFY / "manifest.json").read_text(encoding="utf-8"))["cases"]


def shows(name: str) -> list[dict[str, Any]]:
    return json.loads((ITUNES / f"{name}.expected.json").read_text(encoding="utf-8"))["shows"]


# --------------------------------------------------------------------------- every case


@pytest.mark.parametrize("case", ITUNES_CASES, ids=[c["name"] for c in ITUNES_CASES])
def test_directory_case(case: dict) -> None:
    answer = (ITUNES / case["response"]).read_bytes()
    want = (ITUNES / case["expected"]).read_text(encoding="utf-8")
    assert canonical.dumps(read_directory(answer)) == want


@pytest.mark.parametrize("case", LINK_CASES, ids=[repr(c["input"]) for c in LINK_CASES])
def test_link_case(case: dict) -> None:
    assert classify(case["input"]) == case["expected"]


@pytest.mark.parametrize("case", PAGE_CASES, ids=[c["name"] for c in PAGE_CASES])
def test_spotify_page_case(case: dict) -> None:
    page = (SPOTIFY / case["page"]).read_text(encoding="utf-8")
    assert read_spotify_page(page, case["link"]) == case["expected"]


def test_every_case_file_is_listed() -> None:
    listed = {c["response"] for c in ITUNES_CASES} | {c["expected"] for c in ITUNES_CASES}
    assert listed == {p.name for p in ITUNES.iterdir() if p.name != "manifest.json"}
    pages = {c["page"] for c in PAGE_CASES}
    assert pages == {p.name for p in SPOTIFY.iterdir() if p.name != "manifest.json"}


def test_every_link_kind_is_covered() -> None:
    kinds = {c["expected"]["kind"] for c in LINK_CASES}
    assert kinds == {
        "empty",
        "terms",
        "feed",
        "apple",
        "spotify-show",
        "spotify-episode",
        "unsupported",
    }


# --------------------------------------------------------------------------- restated by hand


def test_directory_keeps_order_and_prefers_large_artwork() -> None:
    basic = shows("search-basic")
    assert [s["title"] for s in basic] == [
        "Copper Hour",
        "Tidepool Minutes: Life Between the Tides",
    ]
    assert basic[0]["artworkUrl"].endswith("600x600bb.jpg")
    assert basic[0]["episodeCount"] == 42


def test_directory_leaves_out_unusable_results() -> None:
    kept = shows("left-out")
    assert [s["id"] for s in kept] == [1500000010, 2**53 - 1]
    # The feed keeps its case: only the scheme's case is ignored when checking it.
    assert kept[1]["feedUrl"] == "HTTP://FEEDS.EXAMPLE.COM/LOUD.XML"


def test_directory_fallbacks() -> None:
    night, untitled, nulls, small, schemes, cafe = shows("fallbacks")
    assert night["title"] == "The Night Desk"  # trackName, as collectionName is only white space
    assert night["feedUrl"] == "https://nightdesk.example.com/feed"
    assert night["artworkUrl"] == "http://images.example.com/night/60x60bb.jpg"
    assert night["episodeCount"] is None  # -1
    assert untitled["title"] is None and untitled["genre"] is None
    assert untitled["episodeCount"] is None  # 12.0 is not an integer literal
    assert nulls["title"] is None and nulls["episodeCount"] is None  # 42 and "12": wrong types
    assert small["artworkUrl"].endswith("30x30bb.jpg") and small["episodeCount"] == 0
    assert schemes["artworkUrl"] is None and schemes["episodeCount"] is None
    assert cafe["title"] == "Café Crème \U0001f3a7" and cafe["episodeCount"] is None


def test_directory_drops_repeats() -> None:
    titles = [s["title"] for s in shows("duplicates")]
    assert titles == [
        "Slow Lathe",
        "Slow Lathe Extras (feed differs in case only)",
        "Kept: the earlier one with this id was left out",
    ]


def test_directory_errors() -> None:
    assert read_directory(b"\xef\xbb\xbf{}") == {"error": "not-json"}  # a byte-order mark
    assert read_directory(b"\xff") == {"error": "not-json"}  # not UTF-8
    assert read_directory(b'"text"') == {"error": "not-directory"}
    assert read_directory(b'{"results": null}') == {"error": "not-directory"}


def test_white_space_is_the_unicode_property() -> None:
    # U+001C is space to Python's str.strip, but not Unicode White_Space.
    assert trim("\x1cA\x1c") == "\x1cA\x1c"
    assert trim("\u2003A\u205f") == "A"
    assert collapse(" a \u3000\n b ") == "a b"
    # U+200B (zero width space) is not White_Space either.
    assert classify("a\u200bb") == {"kind": "terms", "text": "a\u200bb"}


@pytest.mark.parametrize(
    ("text", "url"),
    [
        ("https://example.com/rss", "https://example.com/rss"),
        ("  feed://example.com/rss  ", "https://example.com/rss"),
        ("FEED:HTTPS://example.com/rss", "HTTPS://example.com/rss"),
        ("example.com/rss", "https://example.com/rss"),
        ("ftp://example.com/rss", None),
        ("", None),
        ("a b", None),
    ],
)
def test_feed_addresses_follow_the_apps_rules(text: str, url: str | None) -> None:
    """The same cases as FeedAddressTests in SonicKit and LibraryRepositoryTest on Android."""
    assert normalise_feed_address(text) == url


def test_links_by_hand() -> None:
    assert classify("https://podcasts.apple.com/us/podcast/x/id1500000001?i=1000700000001") == {
        "kind": "apple",
        "id": 1500000001,
    }
    assert classify("spotify:show:2mTUnDkuKUkhiueKcVWoP0")["kind"] == "spotify-show"
    assert classify("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M") == {
        "kind": "unsupported",
        "service": "spotify",
    }
    assert classify("podnews.net/rss") == {"kind": "feed", "url": "https://podnews.net/rss"}
    # A huge id does not overflow: it is out of range.
    huge = "https://podcasts.apple.com/us/podcast/x/id" + "9" * 40
    assert classify(huge) == {"kind": "unsupported", "service": "apple"}


def test_spotify_pages_by_hand() -> None:
    show = read_spotify_page(
        '<meta property="og:title" content="Up Next &amp; Beyond">'
        '<meta property="og:description" content="Podcast · Wren Audio · About it">',
        "spotify-show",
    )
    assert show == {"title": "Up Next & Beyond", "publisher": "Wren Audio"}
    # The same page read as an episode's names "Podcast · Wren Audio" as the show.
    assert read_spotify_page(
        '<meta property="og:description" content="Copper Hour · Episode">', "spotify-episode"
    ) == {"title": "Copper Hour", "publisher": None}
    # A tag without content is passed over; the next og:title counts.
    assert read_spotify_page(
        '<meta property="og:title"><meta property="og:title" content="Second">', "spotify-show"
    ) == {"title": "Second", "publisher": None}
    # A value left open runs to the end of the page.
    assert read_spotify_page('<meta property="og:title" content="Open', "spotify-show") == {
        "title": "Open",
        "publisher": None,
    }


# --------------------------------------------------------------------------- the import's client


@respx.mock
def test_import_directory_refuses_an_answer_it_cannot_read() -> None:
    respx.get(SEARCH_URL).respond(200, text="<html>busy</html>")
    with httpx.Client() as http:
        directory = ItunesDirectory(http, min_interval=0)
        with pytest.raises(DirectoryError):
            directory.search("anything")


@respx.mock
def test_import_directory_keeps_the_new_fields() -> None:
    respx.get(SEARCH_URL).respond(200, content=(ITUNES / "search-basic.response.json").read_bytes())
    with httpx.Client() as http:
        found = ItunesDirectory(http, min_interval=0).search("copper")
    assert found[0].artwork_url == "https://images.example.com/copper/600x600bb.jpg"
    assert found[0].episode_count == 42
    assert found[0].genre == "History"
