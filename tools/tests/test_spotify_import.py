"""Tests for the Spotify import. Every HTTP call is mocked with respx."""

from __future__ import annotations

import base64
import hashlib
import socket
import threading
import urllib.request
from datetime import UTC, date, datetime
from pathlib import Path

import httpx
import pytest
import respx
from defusedxml import ElementTree

from sonic_tools import canonical
from sonic_tools.cli import main
from sonic_tools.kinds import Kind
from sonic_tools.spotify_import import auth
from sonic_tools.spotify_import.directory import SEARCH_URL, DirectoryShow, ItunesDirectory
from sonic_tools.spotify_import.feeds import (
    FeedError,
    FeedItem,
    fetch_feed,
    parse_duration,
    parse_feed,
)
from sonic_tools.spotify_import.matching import (
    match_episode,
    match_show,
    normalise,
    similarity,
)
from sonic_tools.spotify_import.output import (
    OPML_FILE,
    PLAYLIST_FILE,
    REPORT_FILE,
    playlist_name,
    write_outputs,
)
from sonic_tools.spotify_import.run import run_import
from sonic_tools.spotify_import.spotify import (
    API,
    SpotifyClient,
    SpotifyEpisode,
    SpotifyError,
    SpotifyShow,
)
from sonic_tools.validate import validate_bytes

# --------------------------------------------------------------------------- helpers


def spotify_show(sid: str, name: str, publisher: str | None = "Example Media") -> dict:
    raw = {
        "id": sid,
        "name": name,
        "external_urls": {"spotify": f"https://open.spotify.com/show/{sid}"},
    }
    if publisher is not None:
        raw["publisher"] = publisher
    return raw


def spotify_episode(eid: str, name: str, released: str, show: dict) -> dict:
    return {
        "id": eid,
        "name": name,
        "release_date": released,
        "release_date_precision": "day",
        "duration_ms": 1_800_000,
        "show": show,
        "external_urls": {"spotify": f"https://open.spotify.com/episode/{eid}"},
    }


def rss(
    title: str, items: list[tuple[str | None, str, str, str]], guid: str | None = None
) -> bytes:
    """A small feed. Items are (guid or None, title, RFC 2822 date, enclosure URL)."""
    parts = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        '<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd"'
        ' xmlns:podcast="https://podcastindex.org/namespace/1.0"><channel>',
        f"<title>{title}</title>",
    ]
    if guid:
        parts.append(f"<podcast:guid>{guid}</podcast:guid>")
    for item_guid, item_title, pub, url in items:
        parts.append("<item>")
        if item_guid:
            parts.append(f'<guid isPermaLink="false">{item_guid}</guid>')
        parts.append(f"<title>{item_title}</title><pubDate>{pub}</pubDate>")
        parts.append(f'<enclosure url="{url}" type="audio/mpeg" length="1"/>')
        parts.append("<itunes:duration>30:00</itunes:duration></item>")
    parts.append("</channel></rss>")
    return "".join(parts).encode()


def itunes(*results: tuple[int, str, str, str | None]) -> dict:
    return {
        "resultCount": len(results),
        "results": [
            {
                "kind": "podcast",
                "collectionId": cid,
                "collectionName": name,
                "artistName": artist,
                "feedUrl": feed,
            }
            for cid, name, artist, feed in results
        ],
    }


def no_sleep(_seconds: float) -> None:
    pass


# --------------------------------------------------------------------------- auth


def test_pkce_challenge_is_s256_of_the_verifier() -> None:
    pair = auth.make_pkce_pair()
    assert 43 <= len(pair.verifier) <= 128
    digest = hashlib.sha256(pair.verifier.encode()).digest()
    assert pair.challenge == base64.urlsafe_b64encode(digest).rstrip(b"=").decode()


def test_authorize_url_carries_the_request() -> None:
    url = auth.authorize_url("cid", "http://127.0.0.1:8888/callback", "chal", "st")
    assert url.startswith(auth.AUTHORIZE_URL)
    for part in (
        "client_id=cid",
        "code_challenge=chal",
        "code_challenge_method=S256",
        "state=st",
        "user-library-read",
    ):
        assert part in url


@pytest.mark.parametrize(
    ("path", "message"),
    [
        ("/callback?error=access_denied&state=s", "refused"),
        ("/callback?code=abc&state=other", "state"),
        ("/callback?state=s", "no authorisation code"),
    ],
)
def test_parse_callback_rejects_bad_replies(path: str, message: str) -> None:
    with pytest.raises(auth.AuthError, match=message):
        auth.parse_callback(path, "s")


def test_parse_callback_returns_the_code() -> None:
    assert auth.parse_callback("/callback?code=abc&state=s", "s") == "abc"


def _free_port() -> int:
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def test_loopback_server_captures_the_redirect() -> None:
    port = _free_port()
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # straight to loopback

    def send_redirect() -> None:
        url = f"http://127.0.0.1:{port}/callback?code=abc&state=s"
        threading.Thread(target=lambda: opener.open(url, timeout=5).read(), daemon=True).start()

    path = auth.wait_for_redirect(port, timeout=5, on_ready=send_redirect)
    assert auth.parse_callback(path, "s") == "abc"


@respx.mock
def test_exchange_code() -> None:
    route = respx.post(auth.TOKEN_URL).respond(200, json={"access_token": "tok"})
    with httpx.Client() as http:
        assert auth.exchange_code(http, "cid", "code", "http://x/cb", "ver") == "tok"
    sent = route.calls.last.request.content.decode()
    assert "code_verifier=ver" in sent
    assert "grant_type=authorization_code" in sent


@respx.mock
def test_exchange_code_failure() -> None:
    respx.post(auth.TOKEN_URL).respond(400, json={"error": "invalid_grant"})
    with httpx.Client() as http, pytest.raises(auth.AuthError, match="400"):
        auth.exchange_code(http, "cid", "code", "http://x/cb", "ver")


# --------------------------------------------------------------------------- Spotify client


@respx.mock
def test_saved_shows_follow_pages_and_tolerate_missing_publisher() -> None:
    respx.get(f"{API}/me/shows", params={"offset": "0"}).respond(
        200,
        json={"items": [{"show": spotify_show("s1", "One")}], "next": f"{API}/me/shows?offset=50"},
    )
    respx.get(f"{API}/me/shows", params={"offset": "50"}).respond(
        200, json={"items": [{"show": spotify_show("s2", "Two", publisher=None)}], "next": None}
    )
    with httpx.Client() as http:
        shows = SpotifyClient(http, "tok").saved_shows()
    assert [s.name for s in shows] == ["One", "Two"]
    assert shows[1].publisher is None


@respx.mock
def test_saved_episodes_skip_unavailable_and_retry_rate_limits() -> None:
    show = spotify_show("s1", "One")
    respx.get(f"{API}/me/episodes").mock(
        side_effect=[
            httpx.Response(429, headers={"Retry-After": "1"}),
            httpx.Response(
                200,
                json={
                    "items": [
                        {"episode": None},
                        {"episode": spotify_episode("e1", "Pilot", "2026-12-01", show)},
                    ],
                    "next": None,
                },
            ),
        ]
    )
    waits: list[float] = []
    with httpx.Client() as http:
        episodes = SpotifyClient(http, "tok", sleep=waits.append).saved_episodes()
    assert [e.id for e in episodes] == ["e1"]
    assert episodes[0].release_date == date(2026, 12, 1)
    assert waits == [1.0]


@respx.mock
def test_rejected_token_is_reported() -> None:
    respx.get(f"{API}/me/shows").respond(401)
    with httpx.Client() as http, pytest.raises(SpotifyError, match="401"):
        SpotifyClient(http, "tok").saved_shows()


# --------------------------------------------------------------------------- directory


@respx.mock
def test_directory_caches_throttles_and_drops_results_without_feeds() -> None:
    route = respx.get(SEARCH_URL).respond(
        200, json=itunes((1, "One", "A", "https://f/1"), (2, "Two", "B", None))
    )
    now = [100.0]
    waits: list[float] = []
    with httpx.Client() as http:
        directory = ItunesDirectory(
            http, min_interval=3.0, clock=lambda: now[0], sleep=waits.append
        )
        assert [r.title for r in directory.search("one")] == ["One"]
        directory.search("ONE ")  # cached: same term after folding
        now[0] += 1.0
        directory.search("two")
    assert route.call_count == 2
    assert waits == [2.0]


# --------------------------------------------------------------------------- feeds


@pytest.mark.parametrize(
    ("raw", "seconds"),
    [("3600", 3600), ("59:59", 3599), ("1:02:03", 3723), ("90.7", 90), ("", None), ("abc", None)],
)
def test_parse_duration(raw: str, seconds: int | None) -> None:
    assert parse_duration(raw) == seconds


def test_parse_feed_reads_guids_dates_and_enclosures() -> None:
    feed = parse_feed(
        "https://f/1",
        rss(
            "Show",
            [
                ("g1", "First", "Mon, 01 Dec 2026 05:00:00 +0100", "https://m/1.mp3"),
                (None, "No guid", "not a date", "https://m/2.mp3"),
            ],
            guid="917393E3-1B1E-5CEF-ACE4-EDAA54E1F810",
        ),
    )
    assert feed.title == "Show"
    assert feed.podcast_guid == "917393E3-1B1E-5CEF-ACE4-EDAA54E1F810"
    first, second = feed.items
    assert first.published == datetime(2026, 12, 1, 4, 0, tzinfo=UTC)
    assert first.duration_sec == 1800
    assert second.guid == "https://m/2.mp3"  # the enclosure URL stands in for a missing guid
    assert second.published is None


@pytest.mark.parametrize("data", [b"<rss><channel>", b"<html></html>"])
def test_unreadable_feeds_raise(data: bytes) -> None:
    with pytest.raises(FeedError):
        parse_feed("https://f/x", data)


@respx.mock
def test_fetch_feed_keeps_the_final_url_after_a_redirect() -> None:
    respx.get("https://old/feed").respond(301, headers={"Location": "https://new/feed"})
    respx.get("https://new/feed").respond(200, content=rss("Show", []))
    with httpx.Client() as http:
        assert fetch_feed(http, "https://old/feed").url == "https://new/feed"


# --------------------------------------------------------------------------- matching

SHOW = SpotifyShow("s1", "The Curious Minds Podcast", "Example Media", None)


def test_normalise_folds_case_accents_and_punctuation() -> None:
    assert normalise("The Café & Co.: Ep. 1!") == "cafe and co ep 1"


def test_match_show_prefers_the_right_publisher() -> None:
    wrong = DirectoryShow(1, "Curious Minds Podcast", "Someone Else", "https://f/wrong")
    right = DirectoryShow(2, "Curious Minds Podcast", "Example Media", "https://f/right")
    match = match_show(SHOW, [wrong, right])
    assert match is not None
    assert match.result.feed_url == "https://f/right"


def test_match_show_rejects_different_titles() -> None:
    assert match_show(SHOW, [DirectoryShow(1, "Mindful Minutes", "X", "https://f/1")]) is None


def test_match_show_refuses_a_near_title_by_someone_else() -> None:
    """Seen in the real directory: a show a few letters off, by another publisher."""
    show = SpotifyShow("s", "Hardcore History", "Dan Carlin", None)
    other = DirectoryShow(1, "Hardcore Historians", "Madison Shepherd", "https://f/other")
    assert match_show(show, [other]) is None
    # The publisher written another way, or not known, is no objection.
    close = DirectoryShow(2, "Hardcore Histories", "Dan Carlin Media", "https://f/close")
    unknown = DirectoryShow(3, "Hardcore Histories", "", "https://f/unknown")
    assert match_show(show, [other, close]) is not None
    assert match_show(show, [other, unknown]) is not None
    # An exact title stands whatever the publisher is called.
    exact = DirectoryShow(4, "Hardcore History", "Another Name", "https://f/exact")
    assert match_show(show, [exact]) is not None


def item(title: str, day: int | None, guid: str = "g") -> FeedItem:
    published = datetime(2026, 12, day, 5, tzinfo=UTC) if day else None
    return FeedItem(guid, title, published, None, None)


def episode(name: str, released: date | None) -> SpotifyEpisode:
    return SpotifyEpisode("e", name, released, SHOW, None)


@pytest.mark.parametrize(
    ("items", "released", "expected"),
    [
        ([item("Pilot", 8)], date(2026, 12, 1), "g"),  # exact title, 7 days: accepted
        ([item("Pilot", 9)], date(2026, 12, 1), None),  # exact title, 8 days: too far
        ([item("Pilot!", 3)], date(2026, 12, 1), "g"),  # same after folding counts as exact
        ([item("Pilot episode", 2)], date(2026, 12, 1), None),  # different title
        ([item("Pilot", 1, "a"), item("Pilot", 4, "b")], date(2026, 12, 4), "b"),  # nearest
        ([item("Pilot", None)], date(2026, 12, 1), "g"),  # undated item, exact title
        ([item("Pilot", 1)], None, "g"),  # no release date, unique exact title
        ([item("Pilot", 1, "a"), item("Pilot", 2, "b")], None, None),  # ambiguous
    ],
)
def test_match_episode(items: list[FeedItem], released: date | None, expected: str | None) -> None:
    found = match_episode(episode("Pilot", released), items)
    assert (found.guid if found else None) == expected


def test_match_episode_fuzzy_title_needs_a_close_date() -> None:
    near = match_episode(
        episode("Episode 12: The paper clip", date(2026, 12, 1)),
        [item("Episode 12 - The paper clips", 2)],
    )
    far = match_episode(
        episode("Episode 12: The paper clip", date(2026, 12, 1)),
        [item("Episode 12 - The paper clips", 5)],
    )
    assert near is not None
    assert far is None


def test_match_episode_prefers_the_exact_title_to_a_nearer_neighbour() -> None:
    """A daily show's next episode differs by one digit and may have the nearer date."""
    items = [
        FeedItem("102", "Morning Brief 102", datetime(2026, 12, 19, 0, 30, tzinfo=UTC), None, None),
        FeedItem("101", "Morning Brief 101", datetime(2026, 12, 18, 0, 30, tzinfo=UTC), None, None),
    ]
    found = match_episode(episode("Morning Brief 102", date(2026, 12, 18)), items)
    assert found is not None
    assert found.guid == "102"


@pytest.mark.parametrize(
    ("saved", "in_feed", "matches"),
    [
        ("The Fall of Rome, Part 1", "The Fall of Rome, Part 2", False),
        ("Morning Brief 101", "Morning Brief 102", False),
        ("Ep. 07: The paper clip", "Ep. 7: The paper clips", True),  # the same number
        ("#412: A history of the paper clip", "A history of the paper clip", True),  # one has none
    ],
)
def test_match_episode_near_titles_need_the_same_numbers(
    saved: str, in_feed: str, matches: bool
) -> None:
    found = match_episode(episode(saved, date(2026, 12, 18)), [item(in_feed, 18)])
    assert (found is not None) == matches


def test_similarity_counts_every_letter_of_long_titles() -> None:
    """difflib leaves out frequent letters past 200 characters unless told not to."""
    long = "the long history of the paper clip and other small objects that hold it together " * 3
    # 239 letters in common before the last word, then the "o" of "one" and "two", of 242.
    assert similarity(long + "one", long + "two") == 240 / 242


def test_playlist_name() -> None:
    assert playlist_name(date(2026, 12, 19)) == "Spotify, 19 Dec 2026"


# --------------------------------------------------------------------------- end to end

FOLLOWED = spotify_show("show1", "Curious Minds")
SPOTIFY_ONLY = spotify_show("show2", "Spotify Exclusive")
NOT_FOLLOWED = spotify_show("show3", "Podnews", publisher="Podnews LLC")


def mock_library(router: respx.Router) -> None:
    router.get(f"{API}/me/shows").respond(
        200, json={"items": [{"show": FOLLOWED}, {"show": SPOTIFY_ONLY}], "next": None}
    )
    router.get(f"{API}/me/episodes").respond(
        200,
        json={
            "items": [
                {
                    "episode": spotify_episode(
                        "ep1", "A short history of the paper clip", "2026-12-04", FOLLOWED
                    )
                },
                {"episode": spotify_episode("ep2", "Weekly roundup", "2026-12-15", NOT_FOLLOWED)},
                {"episode": spotify_episode("ep3", "An old one", "2019-01-01", FOLLOWED)},
                {"episode": spotify_episode("ep4", "Exclusive talk", "2026-12-10", SPOTIFY_ONLY)},
            ],
            "next": None,
        },
    )

    def search(request: httpx.Request) -> httpx.Response:
        term = request.url.params["term"]
        table = {
            "Curious Minds": itunes(
                (10, "Curious Minds", "Example Media", "https://feeds.example.com/cm.xml")
            ),
            "Podnews": itunes((20, "Podnews", "Podnews LLC", "https://podnews.net/rss")),
        }
        return httpx.Response(200, json=table.get(term, itunes()))

    router.get(SEARCH_URL).mock(side_effect=search)
    router.get("https://feeds.example.com/cm.xml").respond(
        200,
        content=rss(
            "Curious Minds",
            [
                (
                    "cm-212",
                    "A short history of the paper clip",
                    "Fri, 04 Dec 2026 05:00:00 GMT",
                    "https://media.example.com/cm/212.mp3",
                )
            ],
            guid="917393e3-1b1e-5cef-ace4-edaa54e1f810",
        ),
    )
    router.get("https://podnews.net/rss").respond(
        200,
        content=rss(
            "Podnews",
            [
                (
                    None,
                    "Weekly roundup",
                    "Tue, 15 Dec 2026 12:00:00 GMT",
                    "https://podnews.net/audio/2026-12-15.mp3",
                )
            ],
        ),
    )


def test_run_import_and_outputs(tmp_path: Path) -> None:
    with respx.mock(assert_all_called=True) as router, httpx.Client() as http:
        mock_library(router)
        result = run_import(
            SpotifyClient(http, "tok", sleep=no_sleep),
            ItunesDirectory(http, min_interval=0),
            lambda url: fetch_feed(http, url),
        )

    assert [m.show.name for m in result.shows] == ["Curious Minds"]
    assert [s.name for s in result.unmatched_shows] == ["Spotify Exclusive"]
    assert [m.episode.id for m in result.episodes] == ["ep1", "ep2"]
    assert {(m.episode.id, m.reason) for m in result.unmatched_episodes} == {
        ("ep3", "not in the feed any more"),
        ("ep4", "show has no public feed"),
    }

    now = datetime(2026, 12, 19, 10, 0, tzinfo=UTC)
    write_outputs(result, tmp_path, now)

    playlist_bytes = (tmp_path / PLAYLIST_FILE).read_bytes()
    assert validate_bytes(Kind.PLAYLISTS, playlist_bytes, check_canonical=True).ok
    playlist = canonical.loads(playlist_bytes)["playlists"][0]
    assert playlist["name"] == "Spotify, 19 Dec 2026"
    assert playlist["source"] == "spotify"
    first, second = playlist["items"]
    assert first["podcastId"] == "917393e3-1b1e-5cef-ace4-edaa54e1f810"  # from podcast:guid
    assert first["episodeGuid"] == "cm-212"
    assert second["podcastId"] == "9b024349-ccf0-5f69-a609-6b82873eab3c"  # derived from the URL
    assert second["episodeGuid"] == "https://podnews.net/audio/2026-12-15.mp3"

    outlines = ElementTree.parse(tmp_path / OPML_FILE).getroot().findall("./body/outline")
    assert [o.get("xmlUrl") for o in outlines] == ["https://feeds.example.com/cm.xml"]

    report = (tmp_path / REPORT_FILE).read_text(encoding="utf-8")
    assert "Spotify Exclusive" in report
    assert "| Curious Minds | An old one | 2019-01-01 | not in the feed any more |" in report

    with pytest.raises(FileExistsError):
        write_outputs(result, tmp_path, now)  # an earlier import is never overwritten


def test_two_imports_make_two_playlists(tmp_path: Path) -> None:
    ids = []
    for run in ("a", "b"):
        with respx.mock as router, httpx.Client() as http:
            mock_library(router)
            result = run_import(
                SpotifyClient(http, "tok"),
                ItunesDirectory(http, min_interval=0),
                lambda url, http=http: fetch_feed(http, url),
            )
        write_outputs(result, tmp_path / run, datetime(2026, 12, 19, tzinfo=UTC))
        ids.append(
            canonical.loads((tmp_path / run / PLAYLIST_FILE).read_bytes())["playlists"][0]["id"]
        )
    assert ids[0] != ids[1]


def test_cli_with_an_access_token(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    out = tmp_path / "import"
    with respx.mock as router:
        mock_library(router)
        code = main(
            ["spotify-import", "--access-token", "tok", "--out", str(out), "--search-interval", "0"]
        )
    assert code == 0
    assert "Matched 1 of 2 followed shows and 2 of 4 saved episodes." in capsys.readouterr().out
    assert sorted(p.name for p in out.iterdir()) == sorted([OPML_FILE, PLAYLIST_FILE, REPORT_FILE])


def test_cli_without_credentials(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("SONIC_SPOTIFY_CLIENT_ID", raising=False)
    monkeypatch.delenv("SONIC_SPOTIFY_ACCESS_TOKEN", raising=False)
    assert main(["spotify-import"]) == 2
