"""The review app, driven headless with Textual's pilot, over the offline fakes."""

from __future__ import annotations

import asyncio
import logging
import sys
from collections.abc import Awaitable, Callable
from datetime import UTC, datetime
from pathlib import Path

import pytest
import respx
from textual.pilot import Pilot
from textual.widgets import Button, DataTable, Input, RichLog, Select, Static, TabbedContent

from sonic_tools import canonical
from sonic_tools.cli import main
from sonic_tools.spotify_import import tui
from sonic_tools.spotify_import.auth import AuthError
from sonic_tools.spotify_import.output import OPML_FILE, PLAYLIST_FILE, REPORT_FILE
from sonic_tools.spotify_import.session import ImportSession
from sonic_tools.spotify_import.spotify import SpotifyError
from sonic_tools.spotify_import.tui import (
    IN,
    OUT,
    FeedPicker,
    MatchingScreen,
    ReviewScreen,
    SignInScreen,
    SpotifyImportApp,
    WriteScreen,
    run_tui,
)
from tests.spotify_fakes import FakeDirectory, FakeFeeds, FakeLibrary

NOW = datetime(2026, 12, 19, 10, 0, tzinfo=UTC)


def make_app(
    tmp_path: Path,
    *,
    token: str | None = "tok",  # noqa: S107 - a fake token for the fakes
    sign_in: Callable[[Callable[[str], None]], str] | None = None,
    library: object | None = None,
) -> tuple[SpotifyImportApp, list[str]]:
    opened: list[str] = []

    def connect(access_token: str) -> ImportSession:
        assert access_token == "tok"
        return ImportSession(library or FakeLibrary(), FakeDirectory(), FakeFeeds())  # type: ignore[arg-type]

    app = SpotifyImportApp(
        connect=connect,
        out_dir=tmp_path / "out",
        now=NOW,
        token=token,
        sign_in=sign_in,
        open_url=opened.append,
    )
    return app, opened


def drive(app: SpotifyImportApp, scenario: Callable[[Pilot], Awaitable[None]]) -> None:
    async def run() -> None:
        async with app.run_test(size=(150, 45)) as pilot:
            await scenario(pilot)

    asyncio.run(run())


async def until(pilot: Pilot, condition: Callable[[], bool], timeout: float = 5.0) -> None:
    """Waits for what a worker thread hands back to show on screen.

    A worker reports back through ``call_from_thread``, a few event-loop turns
    after it finishes, so waiting for the workers alone is not enough.
    """
    for _ in range(int(timeout / 0.02)):
        if condition():
            # Let what is already queued (focus moves, tab switches) settle first.
            await pilot.pause()
            return
        await pilot.pause(0.02)
    raise AssertionError("the screen never got there")


def on(app: SpotifyImportApp, screen: type) -> Callable[[], bool]:
    """The app shows [screen]; a review screen must also have finished setting up."""

    def check() -> bool:
        current = app.screen
        if not isinstance(current, screen):
            return False
        if isinstance(current, ReviewScreen):
            # Set up, and its first focus applied: focusing the Shows table, which
            # Textual does a few messages later, switches back to the Shows tab.
            return current.loaded and app.focused is not None
        return True

    return check


def cells(table: DataTable, row: int) -> list[str]:
    return [str(cell) for cell in table.get_row_at(row)]


def test_review_toggle_pick_open_and_write(tmp_path: Path) -> None:
    app, opened = make_app(tmp_path)

    async def scenario(pilot: Pilot) -> None:
        await until(pilot, on(app, ReviewScreen))
        shows = app.screen.query_one("#shows", DataTable)
        assert shows.row_count == 4
        assert cells(shows, 0) == [IN, "Curious Minds", "Curious Minds", "1.10", "Matched"]
        assert cells(shows, 1)[1:] == ["Night Owls", "—", "", "No feed found"]
        assert cells(shows, 3)[0] == ""  # Podnews: not followed, so not in the OPML
        assert cells(shows, 3)[4] == "Matched · saved episodes only"

        # Space leaves a followed show out, and puts it back.
        await pilot.press("space")
        assert cells(shows, 0)[0] == OUT
        assert cells(shows, 0)[4] == "Left out"
        await pilot.press("space")
        assert cells(shows, 0)[0] == IN

        # Enter on Night Owls opens the picker; Enter there takes the best candidate.
        await pilot.press("down", "enter")
        assert isinstance(app.screen, FeedPicker)
        await pilot.press("enter")
        await until(pilot, on(app, ReviewScreen))
        assert cells(shows, 1)[2:] == ["Night Owl Radio", "0.82", "Picked by you"]

        # O opens the show in Spotify.
        await pilot.press("o")
        assert opened == ["https://open.spotify.com/show/s-night"]

        # W writes, with the playlist's name as typed.
        await pilot.press("w")
        assert isinstance(app.screen, WriteScreen)
        app.screen.query_one("#name", Input).value = "From Spotify"
        await pilot.click("#write")
        await pilot.pause()

    drive(app, scenario)
    out = tmp_path / "out"
    assert app.return_value == [out / OPML_FILE, out / PLAYLIST_FILE, out / REPORT_FILE]
    assert "owl.xml" in (out / OPML_FILE).read_text(encoding="utf-8")
    playlist = canonical.loads((out / PLAYLIST_FILE).read_bytes())["playlists"][0]
    assert playlist["name"] == "From Spotify"
    assert [i["episodeGuid"] for i in playlist["items"]] == ["cm-212", "pn-1", "owl-9"]


def test_the_picker_takes_a_pasted_feed_and_explains_a_bad_one(tmp_path: Path) -> None:
    app, _ = make_app(tmp_path)

    async def scenario(pilot: Pilot) -> None:
        await until(pilot, on(app, ReviewScreen))
        await pilot.press("down", "down", "enter")  # Spotify Exclusive
        picker = app.screen
        assert isinstance(picker, FeedPicker)
        # Nothing in the directory: only "None of these".
        assert picker.query_one("#candidates").option_count == 1

        picker.query_one("#url", Input).value = "https://example.org/nope"
        await pilot.click("#use-url")
        status = picker.query_one("#picker-status", Static)
        await until(pilot, lambda: "not a feed Sonic can read" in str(status.render()))
        assert app.screen is picker
        # A Button ignores clicks for 0.2 s after a press (its "-active" effect); the
        # fake feed fails at once, so wait as long as a person would at least take.
        use = picker.query_one("#use-url", Button)
        await until(pilot, lambda: not use.has_class("-active"))

        picker.query_one("#url", Input).value = "exclusive.example.org/feed"
        await pilot.click("#use-url")
        await until(pilot, on(app, ReviewScreen))
        shows = app.screen.query_one("#shows", DataTable)
        assert cells(shows, 2)[2:] == ["Spotify Exclusive (public feed)", "pasted", "Pasted by you"]

    drive(app, scenario)


def test_filters_and_the_episodes_tab(tmp_path: Path) -> None:
    app, _ = make_app(tmp_path)

    async def scenario(pilot: Pilot) -> None:
        await until(pilot, on(app, ReviewScreen))
        screen = app.screen
        assert isinstance(screen, ReviewScreen)
        screen.query_one("#show-filter", Select).value = "unmatched"
        await pilot.pause()
        shows = screen.query_one("#shows", DataTable)
        assert [cells(shows, r)[1] for r in range(shows.row_count)] == [
            "Night Owls",
            "Spotify Exclusive",
        ]

        screen.query_one("#tabs", TabbedContent).active = "episodes-tab"
        episodes = screen.query_one("#episodes", DataTable)
        episodes.focus()
        await pilot.pause()
        assert episodes.row_count == 5
        assert cells(episodes, 0)[2:] == [
            "A short history of the paper clip",
            "2026-12-04",
            "Matched",
        ]
        # Space on a matched episode leaves it out of the playlist.
        await pilot.press("space")
        assert cells(episodes, 0)[0] == OUT
        assert len(screen.session.result().excluded_episodes) == 1
        # An unmatched one cannot be put in: nothing changes.
        await pilot.press("down", "down", "space")
        assert cells(episodes, 2)[4] == "show has no public feed"
        assert cells(episodes, 2)[0] == ""

    drive(app, scenario)


def test_sign_in_shows_the_link_then_carries_on(tmp_path: Path) -> None:
    links: list[str] = []

    def fake_sign_in(show_link: Callable[[str], None]) -> str:
        url = "https://accounts.spotify.com/authorize?client_id=abc"
        links.append(url)
        show_link(url)
        return "tok"

    app, _ = make_app(tmp_path, token=None, sign_in=fake_sign_in)

    async def scenario(pilot: Pilot) -> None:
        await pilot.pause()
        assert isinstance(app.screen, SignInScreen)
        await pilot.click("#sign-in")
        await until(pilot, on(app, ReviewScreen))

    drive(app, scenario)
    assert links == ["https://accounts.spotify.com/authorize?client_id=abc"]


def test_a_failed_sign_in_can_be_tried_again(tmp_path: Path) -> None:
    def refused(_show_link: Callable[[str], None]) -> str:
        raise AuthError("Spotify refused the sign-in: access_denied")

    app, _ = make_app(tmp_path, token=None, sign_in=refused)

    async def scenario(pilot: Pilot) -> None:
        await pilot.pause()
        await pilot.click("#sign-in")
        error = app.screen.query_one("#sign-in-error", Static)
        await until(pilot, lambda: "access_denied" in str(error.render()))
        assert isinstance(app.screen, SignInScreen)
        assert app.screen.query_one("#sign-in", Button).disabled is False

    drive(app, scenario)


def test_a_spotify_failure_stops_matching_with_the_reason(tmp_path: Path) -> None:
    class Refusing(FakeLibrary):
        def saved_shows(self) -> list:
            raise SpotifyError("Spotify refused access (403)")

    app, _ = make_app(tmp_path, library=Refusing())

    async def scenario(pilot: Pilot) -> None:
        await until(pilot, on(app, MatchingScreen))
        error = app.screen.query_one("#matching-error", Static)
        await until(pilot, lambda: "403" in str(error.render()))

    drive(app, scenario)


def test_log_lines_reach_the_log_tab(tmp_path: Path) -> None:
    app, _ = make_app(tmp_path)

    async def scenario(pilot: Pilot) -> None:
        await until(pilot, on(app, ReviewScreen))
        # A RichLog draws once it has a size, so open its tab first.
        app.screen.query_one("#tabs", TabbedContent).active = "log-tab"
        await pilot.pause()
        app.log_lines.put("INFO test: hello from a worker")
        # The app drains the queue every 0.25 s.
        log = app.screen.query_one("#log", RichLog)
        await until(pilot, lambda: any("hello from a worker" in line.text for line in log.lines))

    drive(app, scenario)


def test_quitting_writes_nothing(tmp_path: Path) -> None:
    app, _ = make_app(tmp_path)

    async def scenario(pilot: Pilot) -> None:
        await until(pilot, on(app, ReviewScreen))
        await pilot.press("q")

    drive(app, scenario)
    assert app.return_value is None
    assert not (tmp_path / "out").exists()


def test_run_tui_sends_log_lines_to_the_app_and_restores_logging(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path
) -> None:
    seen: dict[str, object] = {}

    def fake_run(self: SpotifyImportApp) -> None:
        logging.getLogger("sonic_tools.test").info("inside the app")
        seen["line"] = self.log_lines.get_nowait()

    monkeypatch.setattr(SpotifyImportApp, "run", fake_run)
    root = logging.getLogger()
    before = (root.handlers[:], root.level)
    assert (
        run_tui(connect=lambda _t: None, out_dir=tmp_path, now=NOW, token="tok", sign_in=None)
        is None
    )  # type: ignore[arg-type,return-value]
    assert "inside the app" in str(seen["line"])
    assert (root.handlers, root.level) == before


def test_the_command_opens_the_app_only_in_a_terminal(
    monkeypatch: pytest.MonkeyPatch, tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    calls: list[dict[str, object]] = []

    def fake_run_tui(**kwargs: object) -> list[Path]:
        calls.append(kwargs)
        return [tmp_path / "subscriptions.opml"]

    monkeypatch.setattr(tui, "run_tui", fake_run_tui)
    monkeypatch.setattr(sys.stdin, "isatty", lambda: True)
    monkeypatch.setattr(sys.stdout, "isatty", lambda: True)
    assert main(["spotify-import", "--access-token", "tok", "--out", str(tmp_path)]) == 0
    assert len(calls) == 1
    assert calls[0]["token"] == "tok"
    assert calls[0]["sign_in"] is None  # a token was given, no client id
    assert "Wrote:" in capsys.readouterr().out

    # --plain never opens it (with no Spotify reachable here, the plain run fails fast).
    monkeypatch.setenv("SONIC_SPOTIFY_ACCESS_TOKEN", "")
    with respx.mock as router:
        router.get(url__regex=r".*").respond(401)
        assert main(["spotify-import", "--access-token", "tok", "--plain"]) == 1
    assert len(calls) == 1
