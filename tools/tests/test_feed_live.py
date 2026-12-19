"""The live check, offline: a fake fetcher stands in for the network."""

from __future__ import annotations

import json
from datetime import UTC, datetime
from pathlib import Path

import httpx
import pytest
import respx

from sonic_tools import canonical
from sonic_tools.cli import main
from sonic_tools.feeds import live
from sonic_tools.feeds.live import LiveFeed, http_fetcher, run_live_check, slug
from sonic_tools.feeds.reader import read_to_json
from sonic_tools.paths import repo_root

NOW = datetime(2026, 12, 19, 12, 0, tzinfo=UTC)
GOOD = b"""<?xml version="1.0"?><rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd">
<channel><title>Good</title>
<item><guid>a</guid><title>A</title><pubDate>sometime</pubDate><itunes:duration>long</itunes:duration>
<enclosure url="https://m.example.com/a.mp3" type="audio/mpeg" length="1"/></item>
<item><guid>a</guid><title>A again</title></item>
</channel></rss>"""


def fake_fetch(url: str) -> bytes:
    if "down" in url:
        raise httpx.ConnectError("no route")
    if "html" in url:
        return b"<html><body>moved<br></body></html>"
    return GOOD


def test_run_live_check_writes_a_corpus_shaped_folder(tmp_path: Path) -> None:
    feeds = [
        LiveFeed("Good Show", "https://feeds.example.com/good.xml"),
        LiveFeed("Down Show", "https://down.example.com/feed"),
        LiveFeed("HTML Show", "https://html.example.com/feed"),
    ]
    results = run_live_check(feeds, tmp_path, fake_fetch, now=NOW)
    assert [r.status for r in results] == ["ok", "fetch-failed", "not-xml"]

    good = results[0]
    assert (good.items, dict(good.skipped)) == (1, {"duplicate-key": 1})
    assert good.unparsed == {"pubDate": ["sometime"], "itunes:duration": ["long"]}

    manifest = json.loads((tmp_path / "manifest.json").read_text())
    assert [c["name"] for c in manifest["cases"]] == ["00-good-show", "02-html-show"]
    for case in manifest["cases"]:  # same contract as the committed corpus
        data = (tmp_path / case["feed"]).read_bytes()
        stored = (tmp_path / case["expected"]).read_text()
        assert canonical.dumps(read_to_json(data, case["feedUrl"])) == stored

    report = (tmp_path / "report.md").read_text()
    assert "3 feeds" in report
    assert "`sometime`" in report
    assert "Down Show (fetch-failed)" in report


def test_a_reader_crash_is_reported_not_raised(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    def explode(_data: bytes, _url: str) -> None:
        raise RuntimeError("boom")

    monkeypatch.setattr(live, "read_feed", explode)
    (result,) = run_live_check(
        [LiveFeed("X", "https://x.example.com/f")], tmp_path, fake_fetch, now=NOW
    )
    assert result.status == "crashed"
    assert "boom" in result.detail
    assert json.loads((tmp_path / "manifest.json").read_text())["cases"] == []


@pytest.mark.parametrize(
    ("name", "expected"),
    [("NHKラジオニュース", "03-nhk"), ("99% Invisible", "03-99-invisible"), ("???", "03-feed")],
)
def test_slug(name: str, expected: str) -> None:
    assert slug(3, name) == expected


@respx.mock
def test_http_fetcher_follows_redirects_and_caps_size(monkeypatch: pytest.MonkeyPatch) -> None:
    respx.get("https://old.example.com/f").respond(
        301, headers={"Location": "https://new.example.com/f"}
    )
    respx.get("https://new.example.com/f").respond(200, content=GOOD)
    respx.get("https://big.example.com/f").respond(200, content=b"x" * 2048)
    monkeypatch.setattr(live, "MAX_BYTES", 1024)
    with httpx.Client() as client:
        fetch = http_fetcher(client)
        assert fetch("https://old.example.com/f") == GOOD
        with pytest.raises(ValueError, match="larger"):
            fetch("https://big.example.com/f")


def test_committed_feed_list_is_well_formed() -> None:
    feeds = live.load_list(repo_root() / "fixtures" / "feeds" / "live-feeds.json")
    assert len(feeds) >= 30
    assert all(f.feed_url.startswith(("http://", "https://")) for f in feeds)
    assert len({f.feed_url for f in feeds}) == len(feeds)


def test_cli_read(capsys: pytest.CaptureFixture[str]) -> None:
    case = repo_root() / "fixtures" / "feeds" / "cases" / "minimal.xml"
    url = "https://feeds.example.com/minimal.xml"
    assert main(["feeds", "read", str(case), "--feed-url", url]) == 0
    assert json.loads(capsys.readouterr().out)["feed"]["title"] == "Minimal Show"


def test_cli_read_reports_errors(capsys: pytest.CaptureFixture[str]) -> None:
    case = repo_root() / "fixtures" / "feeds" / "cases" / "error-atom.xml"
    assert main(["feeds", "read", str(case)]) == 1
    assert json.loads(capsys.readouterr().out) == {"error": "not-rss"}


def test_cli_live(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    feed_list = tmp_path / "list.json"
    feed_list.write_text(
        json.dumps({"feeds": [{"name": "Good", "feedUrl": "https://g.example.com/f"}]})
    )
    with respx.mock as router:
        router.get("https://g.example.com/f").respond(200, content=GOOD)
        code = main(["feeds", "live", "--list", str(feed_list), "--out", str(tmp_path / "out")])
    assert code == 0
    assert "Read 1 of 1 feeds" in capsys.readouterr().out
    assert (tmp_path / "out" / "00-good.xml").is_file()
