"""``sonic-tools spotify-import`` as a terminal app (Textual).

Four steps, each its own screen:

1. **Sign in** to Spotify in the browser (skipped when a token is given).
2. **Matching**: reads the library, finds each show's feed in the directory
   (about three seconds apart, as Apple asks) and matches the saved episodes,
   with progress and a table that fills in as it goes.
3. **Review**: every show and saved episode with what was found. Space leaves
   a row out or puts it back; Enter on a show opens the feed picker (another
   directory result, a new search, a pasted feed address, or no feed); O opens
   the row in Spotify. A Log tab shows what happened.
4. **Write**: the folder and the playlist's name, then the same three files
   as the plain command, checked against the Drive file contract.

All the import logic is in ``ImportSession``; this module only shows it and
passes the owner's choices back. Network calls run in worker threads and
report back with ``call_from_thread``. Logging goes to the Log tab: anything
printed to the terminal would scribble over the screen.
"""

from __future__ import annotations

import logging
import queue
import webbrowser
from collections.abc import Callable
from datetime import datetime
from pathlib import Path
from typing import cast

import httpx
from rich.text import Text
from textual import on, work
from textual.app import App, ComposeResult
from textual.binding import Binding
from textual.containers import Horizontal, Vertical
from textual.screen import ModalScreen, Screen
from textual.widgets import (
    Button,
    DataTable,
    Footer,
    Header,
    Input,
    Label,
    LoadingIndicator,
    OptionList,
    ProgressBar,
    RichLog,
    Select,
    Static,
    TabbedContent,
    TabPane,
)
from textual.widgets.option_list import Option

from sonic_tools.spotify_import.auth import AuthError
from sonic_tools.spotify_import.feeds import FeedError
from sonic_tools.spotify_import.matching import FeedSource, ShowMatch, is_confident
from sonic_tools.spotify_import.output import (
    OPML_FILE,
    PLAYLIST_FILE,
    REPORT_FILE,
    playlist_name,
    write_outputs,
)
from sonic_tools.spotify_import.session import EpisodeEntry, ImportSession, ShowEntry
from sonic_tools.spotify_import.spotify import SpotifyError

log = logging.getLogger(__name__)

#: Builds a session for an access token (the CLI wires in the real clients).
Connect = Callable[[str], ImportSession]
#: Runs the browser sign-in, handing the sign-in address to its argument; returns a token.
SignIn = Callable[[Callable[[str], None]], str]

#: The "In" column: going into the file, or left out (an en dash).
IN, OUT = "\u2713", "\u2013"


def _count(n: int, one: str, many: str) -> str:
    return f"{n} {one if n == 1 else many}"


def _show_status(entry: ShowEntry) -> str:
    if entry.followed and not entry.included:
        status = "Left out"
    elif entry.chosen is None:
        status = "No feed (your choice)" if entry.cleared else "No feed found"
    elif entry.chosen.source is FeedSource.PICKED:
        status = "Picked by you"
    elif entry.chosen.source is FeedSource.PASTED:
        status = "Pasted by you"
    else:
        status = "Matched"
    return status if entry.followed else f"{status} · saved episodes only"


def _score(match: ShowMatch | None) -> str:
    if match is None:
        return ""
    return "pasted" if match.source is FeedSource.PASTED else f"{match.score:.2f}"


def _episode_status(entry: EpisodeEntry) -> str:
    if entry.item is None:
        return entry.reason or "not matched yet"
    return "Matched" if entry.included else "Left out"


def _app(screen: Screen[object]) -> SpotifyImportApp:
    """The screen's app, typed: every screen here belongs to a SpotifyImportApp."""
    return cast("SpotifyImportApp", screen.app)


class _QueueHandler(logging.Handler):
    """Hands formatted log lines to the Log tab, from any thread."""

    def __init__(self, lines: queue.SimpleQueue[str]) -> None:
        super().__init__()
        self.lines = lines

    def emit(self, record: logging.LogRecord) -> None:
        self.lines.put(self.format(record))


# --------------------------------------------------------------------------- sign in


class SignInScreen(Screen[None]):
    BINDINGS = [Binding("q", "app.quit", "Quit")]  # noqa: RUF012 - read by Textual

    def compose(self) -> ComposeResult:
        yield Header()
        with Vertical(id="sign-in-panel"):
            yield Static(
                Text(
                    "Sonic reads the shows you follow and the episodes you saved on Spotify, "
                    "finds each show's public feed, and lets you check every match before "
                    "anything is written. Nothing is changed on Spotify."
                ),
                classes="lead",
            )
            yield Button("Sign in with Spotify", id="sign-in", variant="primary")
            yield Static("", id="link")
            yield LoadingIndicator(id="waiting")
            yield Static("", id="sign-in-error", classes="error")
        yield Footer()

    def on_mount(self) -> None:
        self.query_one("#waiting").display = False

    @on(Button.Pressed, "#sign-in")
    def start(self) -> None:
        self.query_one("#sign-in", Button).disabled = True
        self.query_one("#waiting").display = True
        self.query_one("#sign-in-error", Static).update("")
        self._sign_in()

    @work(thread=True, exclusive=True, group="sign-in")
    def _sign_in(self) -> None:
        app = _app(self)
        try:
            token = app.sign_in(lambda url: app.call_from_thread(self._show_link, url))
        except (AuthError, OSError, httpx.HTTPError) as error:
            log.error("sign-in failed: %s", error)
            app.call_from_thread(self._failed, str(error))
            return
        app.call_from_thread(app.start_matching, token)

    def _show_link(self, url: str) -> None:
        self.query_one("#link", Static).update(
            Text.assemble(
                "Waiting for Spotify. If the browser did not open, visit:\n", (url, "underline")
            )
        )

    def _failed(self, message: str) -> None:
        self.query_one("#waiting").display = False
        self.query_one("#sign-in", Button).disabled = False
        self.query_one("#sign-in-error", Static).update(Text(f"Sign-in failed: {message}"))


# --------------------------------------------------------------------------- matching


class MatchingScreen(Screen[None]):
    BINDINGS = [Binding("q", "app.quit", "Quit")]  # noqa: RUF012 - read by Textual

    def __init__(self, token: str) -> None:
        super().__init__()
        self.token = token

    def compose(self) -> ComposeResult:
        yield Header()
        with Vertical(id="matching-panel"):
            yield Static(Text("Reading your Spotify library…"), id="status")
            yield ProgressBar(total=None, show_eta=False, id="progress")
            yield Static("", id="matching-error", classes="error")
            yield DataTable(id="found", cursor_type="none", zebra_stripes=True)
        yield Footer()

    def on_mount(self) -> None:
        self.query_one("#found", DataTable).add_columns("Spotify show", "Feed found", "Score")
        self._run()

    @work(thread=True, exclusive=True, group="matching")
    def _run(self) -> None:
        app = _app(self)
        try:
            session = app.connect(self.token)
            session.load_library()
            shows = session.shows_needing_feeds()
            with_episodes = [entry for entry in shows if entry.episode_ids]
            app.call_from_thread(self._total, len(shows) + len(with_episodes))
            for index, entry in enumerate(shows, 1):
                app.call_from_thread(
                    self._status, f"Finding feeds: {index} of {len(shows)}, {entry.show.name}"
                )
                session.find_feed(entry.show.id)
                app.call_from_thread(self._found, entry)
            for index, entry in enumerate(with_episodes, 1):
                app.call_from_thread(
                    self._status,
                    f"Matching saved episodes: {index} of {len(with_episodes)}, {entry.show.name}",
                )
                session.match_episodes(entry.show.id)
                app.call_from_thread(self._advance)
        except (SpotifyError, httpx.HTTPError) as error:
            log.error("%s", error)
            app.call_from_thread(self._failed, str(error))
            return
        app.call_from_thread(app.start_review, session)

    def _total(self, total: int) -> None:
        self.query_one("#progress", ProgressBar).update(total=max(total, 1), progress=0)

    def _status(self, message: str) -> None:
        self.query_one("#status", Static).update(Text(message))

    def _found(self, entry: ShowEntry) -> None:
        feed = entry.chosen.result.title if entry.chosen else "—"
        table = self.query_one("#found", DataTable)
        table.add_row(Text(entry.show.name), Text(feed), Text(_score(entry.chosen)))
        table.move_cursor(row=table.row_count - 1)
        self._advance()

    def _advance(self) -> None:
        self.query_one("#progress", ProgressBar).advance(1)

    def _failed(self, message: str) -> None:
        self._status("Stopped.")
        self.query_one("#matching-error", Static).update(
            Text(f"{message}\nPress Q to quit, then try again.")
        )


# --------------------------------------------------------------------------- review


SHOW_FILTERS = [
    ("All shows", "all"),
    ("Matched", "matched"),
    ("Not matched", "unmatched"),
    ("Left out", "excluded"),
]
EPISODE_FILTERS = [
    ("All saved episodes", "all"),
    ("Matched", "matched"),
    ("Not matched", "unmatched"),
    ("Left out", "excluded"),
]


def _show_passes(entry: ShowEntry, view: str) -> bool:
    left_out = entry.followed and not entry.included
    return {
        "all": True,
        "matched": entry.chosen is not None and not left_out,
        "unmatched": entry.chosen is None and not left_out,
        "excluded": left_out,
    }[view]


def _episode_passes(entry: EpisodeEntry, view: str) -> bool:
    return {
        "all": True,
        "matched": entry.matched and entry.included,
        "unmatched": not entry.matched,
        "excluded": entry.matched and not entry.included,
    }[view]


class ReviewScreen(Screen[None]):
    BINDINGS = [  # noqa: RUF012 - Textual reads this class attribute
        Binding("space", "toggle", "Include / leave out"),
        Binding("enter", "change", "Change feed"),
        Binding("o", "open_spotify", "Open in Spotify"),
        Binding("w", "write", "Write files"),
        Binding("q", "app.quit", "Quit"),
    ]

    def __init__(self, session: ImportSession) -> None:
        super().__init__()
        self.session = session
        # Row keys in table order, so a cursor position names its show or episode.
        self._show_rows: list[str] = []
        self._episode_rows: list[str] = []
        self._ready = False  # the tables have their columns
        #: Set once mounted, filled and focused: tests wait for it before acting.
        self.loaded = False

    def compose(self) -> ComposeResult:
        yield Header()
        yield Static("", id="summary")
        with TabbedContent(id="tabs"):
            with TabPane("Shows", id="shows-tab"):
                yield Select(SHOW_FILTERS, value="all", allow_blank=False, id="show-filter")
                yield DataTable(id="shows", cursor_type="row", zebra_stripes=True)
            with TabPane("Saved episodes", id="episodes-tab"):
                yield Select(EPISODE_FILTERS, value="all", allow_blank=False, id="episode-filter")
                yield DataTable(id="episodes", cursor_type="row", zebra_stripes=True)
            with TabPane("Log", id="log-tab"):
                yield RichLog(id="log", wrap=True, markup=False, highlight=False)
        yield Footer()

    def on_mount(self) -> None:
        self.query_one("#shows", DataTable).add_columns(
            "In", "Spotify show", "Feed", "Score", "Status"
        )
        self.query_one("#episodes", DataTable).add_columns(
            "In", "Show", "Saved episode", "Released", "Status"
        )
        self._ready = True
        self.refresh_tables()
        self.query_one("#shows", DataTable).focus()
        self.loaded = True

    # --- Drawing ---

    def refresh_tables(self) -> None:
        """Redraws both tables and the summary, keeping each cursor where it was."""
        if not self._ready:
            return
        shows = self.query_one("#shows", DataTable)
        view = str(self.query_one("#show-filter", Select).value)
        row = shows.cursor_row
        shows.clear()
        self._show_rows = []
        for entry in self.session.shows.values():
            if not _show_passes(entry, view):
                continue
            mark = (IN if entry.included else OUT) if entry.followed else ""
            feed = entry.chosen.result.title if entry.chosen else "—"
            shows.add_row(
                Text(mark),
                Text(entry.show.name),
                Text(feed),
                Text(_score(entry.chosen)),
                Text(_show_status(entry)),
            )
            self._show_rows.append(entry.show.id)
        if self._show_rows:
            shows.move_cursor(row=min(row, len(self._show_rows) - 1))

        episodes = self.query_one("#episodes", DataTable)
        view = str(self.query_one("#episode-filter", Select).value)
        row = episodes.cursor_row
        episodes.clear()
        self._episode_rows = []
        for entry in self.session.episodes.values():
            if not _episode_passes(entry, view):
                continue
            mark = (IN if entry.included else OUT) if entry.matched else ""
            released = entry.episode.release_date.isoformat() if entry.episode.release_date else "?"
            episodes.add_row(
                Text(mark),
                Text(entry.episode.show.name),
                Text(entry.episode.name),
                Text(released),
                Text(_episode_status(entry)),
            )
            self._episode_rows.append(entry.episode.id)
        if self._episode_rows:
            episodes.move_cursor(row=min(row, len(self._episode_rows) - 1))
        self._summarise()

    def _summarise(self) -> None:
        result = self.session.result()
        self.query_one("#summary", Static).update(
            Text(
                f"Shows: {len(result.shows)} to follow, {len(result.unmatched_shows)} without a "
                f"feed, {len(result.excluded_shows)} left out.  Saved episodes: "
                f"{len(result.episodes)} for the playlist, {len(result.unmatched_episodes)} not "
                f"matched, {len(result.excluded_episodes)} left out.\n"
                "Space: include or leave out.  Enter: change a show's feed.  W: write the files."
            )
        )

    def append_log(self, line: str) -> None:
        self.query_one("#log", RichLog).write(line)

    # --- What the cursor is on ---

    def _on_shows_tab(self) -> bool:
        return self.query_one("#tabs", TabbedContent).active == "shows-tab"

    def _current_show(self) -> ShowEntry | None:
        if not self._show_rows:
            return None
        row = self.query_one("#shows", DataTable).cursor_row
        return self.session.shows[self._show_rows[row]]

    def _current_episode(self) -> EpisodeEntry | None:
        if not self._episode_rows:
            return None
        row = self.query_one("#episodes", DataTable).cursor_row
        return self.session.episodes[self._episode_rows[row]]

    # --- Actions ---

    @on(Select.Changed)
    def _filter(self) -> None:
        self.refresh_tables()

    def action_toggle(self) -> None:
        if self._on_shows_tab():
            show = self._current_show()
            if show is None:
                return
            if not show.followed:
                self.notify(
                    "You do not follow this show; it is here for its saved episodes.",
                    severity="warning",
                )
                return
            self.session.set_show_included(show.show.id, not show.included)
        else:
            episode = self._current_episode()
            if episode is None:
                return
            if not episode.matched:
                self.notify("Only a matched episode can go into the playlist.", severity="warning")
                return
            self.session.set_episode_included(episode.episode.id, not episode.included)
        self.refresh_tables()

    def action_change(self) -> None:
        if self._on_shows_tab():
            show = self._current_show()
        else:
            episode = self._current_episode()
            show = self.session.shows[episode.episode.show.id] if episode else None
        if show is not None:
            self.app.push_screen(FeedPicker(self.session, show.show.id), self._picked)

    @on(DataTable.RowSelected)
    def _row_selected(self) -> None:
        # Enter on a table row: the table takes the key, so open the picker here.
        self.action_change()

    def _picked(self, changed: bool | None) -> None:
        if changed:
            self.refresh_tables()

    def action_open_spotify(self) -> None:
        app = _app(self)
        if self._on_shows_tab():
            show = self._current_show()
            url = show.show.url if show else None
        else:
            episode = self._current_episode()
            url = episode.episode.url if episode else None
        if url:
            app.open_url(url)

    def action_write(self) -> None:
        app = _app(self)
        app.push_screen(WriteScreen(self.session, app.out_dir, app.now), self._written)

    def _written(self, paths: list[Path] | None) -> None:
        if paths:
            self.app.exit(paths)


# --------------------------------------------------------------------------- feed picker


class FeedPicker(ModalScreen[bool]):
    """Another feed for one show: a directory result, a new search, a pasted address, or none."""

    BINDINGS = [Binding("escape", "cancel", "Cancel")]  # noqa: RUF012 - read by Textual

    def __init__(self, session: ImportSession, show_id: str) -> None:
        super().__init__()
        self.session = session
        self.show_id = show_id
        self.entry = session.shows[show_id]

    def compose(self) -> ComposeResult:
        show = self.entry.show
        with Vertical(id="picker"):
            yield Static(
                Text.assemble(
                    (show.name, "bold"), (f"  ·  {show.publisher}" if show.publisher else "", "dim")
                )
            )
            yield Label("Pick the right feed:")
            yield OptionList(id="candidates", markup=False)
            with Horizontal(classes="row"):
                yield Input(value=show.name, placeholder="Search the directory for…", id="term")
                yield Button("Search", id="search")
            with Horizontal(classes="row"):
                yield Input(placeholder="Or paste the show's feed address", id="url")
                yield Button("Use this feed", id="use-url")
            yield Static("", id="picker-status", classes="error")
            with Horizontal(classes="buttons"):
                yield Button("Cancel", id="cancel")

    def on_mount(self) -> None:
        self._fill(self.entry.candidates)
        self.query_one("#candidates", OptionList).focus()

    def _fill(self, candidates: list[ShowMatch]) -> None:
        self.candidates = candidates
        chosen = self.entry.chosen
        options: list[Option] = []
        for index, match in enumerate(candidates):
            notes = [f"{match.score:.2f}"]
            if not is_confident(match):
                notes.append("weak match")
            if chosen is not None and chosen.result.feed_url == match.result.feed_url:
                notes.append("in use")
            author = f", {match.result.author}" if match.result.author else ""
            options.append(
                Option(f"{match.result.title}{author}  ({'; '.join(notes)})", id=str(index))
            )
        options.append(Option("None of these: no feed for this show", id="none"))
        option_list = self.query_one("#candidates", OptionList)
        option_list.set_options(options)
        option_list.highlighted = 0  # the best candidate: Enter takes it

    def _status(self, message: str) -> None:
        self.query_one("#picker-status", Static).update(Text(message))

    @on(OptionList.OptionSelected)
    def _choose(self, event: OptionList.OptionSelected) -> None:
        option_id = event.option.id
        match = None if option_id == "none" else self.candidates[int(option_id or 0)]
        self._status("Matching its saved episodes…")
        self._apply(match)

    @work(thread=True, exclusive=True, group="picker")
    def _apply(self, match: ShowMatch | None) -> None:
        # Choosing fetches the feed to rematch saved episodes: network, so off the UI thread.
        self.session.choose(self.show_id, match)
        self.app.call_from_thread(self.dismiss, True)

    @on(Button.Pressed, "#search")
    @on(Input.Submitted, "#term")
    def _search(self) -> None:
        term = self.query_one("#term", Input).value.strip()
        if term:
            self._status(f"Searching for {term}…")
            self._run_search(term)

    @work(thread=True, exclusive=True, group="picker")
    def _run_search(self, term: str) -> None:
        try:
            found = self.session.search_again(self.show_id, term)
        except httpx.HTTPError as error:
            self.app.call_from_thread(self._status, f"The search failed: {error}")
            return
        self.app.call_from_thread(self._searched, found)

    def _searched(self, found: list[ShowMatch]) -> None:
        self._fill(found)
        self._status("" if found else "Nothing found; try other words, or paste the feed address.")

    @on(Button.Pressed, "#use-url")
    @on(Input.Submitted, "#url")
    def _use_url(self) -> None:
        url = self.query_one("#url", Input).value.strip()
        if url:
            self._status("Reading the feed…")
            self._read_feed(url)

    @work(thread=True, exclusive=True, group="picker")
    def _read_feed(self, url: str) -> None:
        try:
            self.session.use_feed_url(self.show_id, url)
        except FeedError as error:
            self.app.call_from_thread(self._status, f"That is not a feed Sonic can read: {error}")
            return
        self.app.call_from_thread(self.dismiss, True)

    @on(Button.Pressed, "#cancel")
    def action_cancel(self) -> None:
        self.dismiss(False)


# --------------------------------------------------------------------------- write


class WriteScreen(ModalScreen[list[Path] | None]):
    BINDINGS = [Binding("escape", "back", "Back")]  # noqa: RUF012 - read by Textual

    def __init__(self, session: ImportSession, out_dir: Path, now: datetime) -> None:
        super().__init__()
        self.session = session
        self.out_dir = out_dir
        self.now = now

    def compose(self) -> ComposeResult:
        result = self.session.result()
        with Vertical(id="write-panel"):
            yield Static(
                Text(
                    f"Writes {OPML_FILE} ({_count(len(result.shows), 'show', 'shows')}), "
                    f"{PLAYLIST_FILE} ({_count(len(result.episodes), 'episode', 'episodes')}) "
                    f"and {REPORT_FILE}. Either app imports the first two."
                )
            )
            yield Label("Folder")
            yield Input(value=str(self.out_dir), id="folder")
            yield Label("Playlist name")
            yield Input(value=playlist_name(self.now.date()), id="name", max_length=200)
            yield Static("", id="write-status", classes="error")
            with Horizontal(classes="buttons"):
                yield Button("Write", id="write", variant="primary")
                yield Button("Back", id="back")

    @on(Button.Pressed, "#write")
    def _write(self) -> None:
        folder = Path(self.query_one("#folder", Input).value.strip()).expanduser()
        name = self.query_one("#name", Input).value.strip() or None
        try:
            paths = write_outputs(self.session.result(), folder, self.now, name)
        except (FileExistsError, ValueError, OSError) as error:
            self.query_one("#write-status", Static).update(Text(str(error)))
            return
        log.info("wrote %s", ", ".join(str(p) for p in paths))
        self.dismiss(paths)

    @on(Button.Pressed, "#back")
    def action_back(self) -> None:
        self.dismiss(None)


# --------------------------------------------------------------------------- the app


class SpotifyImportApp(App[list[Path] | None]):
    TITLE = "Sonic: import from Spotify"
    CSS = """
    #sign-in-panel, #matching-panel { padding: 1 2; height: 1fr; }
    #sign-in-panel > * { margin-bottom: 1; }
    #waiting { height: 3; }
    #found { height: 1fr; }
    #summary { padding: 0 1; height: auto; }
    #show-filter, #episode-filter { width: 30; margin: 0 0 1 0; }
    .error { color: $error; }
    FeedPicker, WriteScreen { align: center middle; }
    #picker, #write-panel {
        width: 100; max-width: 100%; height: auto; max-height: 90%;
        padding: 1 2; border: thick $accent; background: $surface;
    }
    #candidates { height: auto; max-height: 14; margin-bottom: 1; }
    /* Room for a message is kept, so the dialog does not jump when one appears. */
    #picker-status, #write-status { height: 2; }
    #write-panel Label { margin-top: 1; }
    .row { height: auto; margin-bottom: 1; }
    .row Input { width: 1fr; }
    .buttons { height: auto; align-horizontal: right; }
    .buttons Button { margin-left: 1; }
    """
    BINDINGS = [Binding("ctrl+q", "quit", "Quit", show=False)]  # noqa: RUF012 - read by Textual

    def __init__(
        self,
        *,
        connect: Connect,
        out_dir: Path,
        now: datetime,
        token: str | None = None,
        sign_in: SignIn | None = None,
        open_url: Callable[[str], object] = webbrowser.open,
        log_lines: queue.SimpleQueue[str] | None = None,
    ) -> None:
        super().__init__()
        if token is None and sign_in is None:
            raise ValueError("a token or a way to sign in is needed")
        self.connect = connect
        self.out_dir = out_dir
        self.now = now
        self.token = token
        self._sign_in = sign_in
        self.open_url = open_url
        self.log_lines = log_lines or queue.SimpleQueue()
        self._log_backlog: list[str] = []

    def sign_in(self, show_link: Callable[[str], None]) -> str:
        if self._sign_in is None:
            raise AuthError("no way to sign in was given")
        return self._sign_in(show_link)

    def on_mount(self) -> None:
        self.set_interval(0.25, self._drain_log)
        if self.token:
            self.start_matching(self.token)
        else:
            self.push_screen(SignInScreen())

    def start_matching(self, token: str) -> None:
        screen = MatchingScreen(token)
        if isinstance(self.screen, SignInScreen):
            self.switch_screen(screen)
        else:
            self.push_screen(screen)

    def start_review(self, session: ImportSession) -> None:
        self.switch_screen(ReviewScreen(session))

    def _drain_log(self) -> None:
        """Moves queued log lines to the Log tab once it exists (kept until then)."""
        while not self.log_lines.empty():
            self._log_backlog.append(self.log_lines.get_nowait())
        if self._log_backlog and isinstance(self.screen, ReviewScreen):
            for line in self._log_backlog:
                self.screen.append_log(line)
            self._log_backlog.clear()


def run_tui(
    *,
    connect: Connect,
    out_dir: Path,
    now: datetime,
    token: str | None,
    sign_in: SignIn | None,
) -> list[Path] | None:
    """Runs the app in this terminal; returns the files written, or None if quit first.

    While it runs, log records go to its Log tab instead of the terminal.
    """
    lines: queue.SimpleQueue[str] = queue.SimpleQueue()
    handler = _QueueHandler(lines)
    handler.setFormatter(logging.Formatter("%(levelname)s %(name)s: %(message)s"))
    root = logging.getLogger()
    saved_handlers, saved_level = root.handlers[:], root.level
    httpx_logger = logging.getLogger("httpx")
    saved_httpx_level = httpx_logger.level
    root.handlers = [handler]
    root.setLevel(min(saved_level or logging.WARNING, logging.INFO))
    httpx_logger.setLevel(logging.WARNING)  # one line per request would bury the rest
    try:
        app = SpotifyImportApp(
            connect=connect, out_dir=out_dir, now=now, token=token, sign_in=sign_in, log_lines=lines
        )
        return app.run()
    finally:
        root.handlers = saved_handlers
        root.setLevel(saved_level)
        httpx_logger.setLevel(saved_httpx_level)
