"""End-to-end tests of the ``sonic-tools`` command."""

from __future__ import annotations

from pathlib import Path

import pytest

from sonic_tools import canonical
from sonic_tools.cli import EXIT_INVALID, EXIT_NEWER, EXIT_OK, main
from sonic_tools.paths import fixtures_dir

FILES = fixtures_dir() / "files"


def test_validate_exit_codes(capsys: pytest.CaptureFixture[str]) -> None:
    assert main(["validate", str(FILES / "valid" / "saved-full.json")]) == EXIT_OK
    assert main(["validate", str(FILES / "newer" / "progress-v3.json")]) == EXIT_NEWER
    invalid = FILES / "invalid" / "saved-missing-guid.json"
    newer = FILES / "newer" / "subscriptions-v2.json"
    assert main(["validate", str(newer), str(invalid)]) == EXIT_INVALID
    assert "episodeGuid" in capsys.readouterr().out


def test_validate_canonical_flag() -> None:
    path = FILES / "valid" / "subscriptions-offset-timestamps.json"
    assert main(["validate", str(path)]) == EXIT_OK
    assert main(["validate", "--canonical", str(path)]) == EXIT_INVALID


def test_format_write_makes_a_file_canonical(tmp_path: Path) -> None:
    target = tmp_path / "subscriptions.json"
    target.write_bytes((FILES / "valid" / "subscriptions-offset-timestamps.json").read_bytes())
    assert main(["format", "--write", str(target)]) == EXIT_OK
    assert main(["validate", "--canonical", str(target)]) == EXIT_OK


def test_merge_command_prints_a_valid_file(
    tmp_path: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    local = FILES / "valid" / "subscriptions-minimal.json"
    remote = FILES / "valid" / "subscriptions-full.json"
    code = main(
        [
            "merge",
            "--kind",
            "subscriptions",
            "--local",
            str(local),
            "--remote",
            str(remote),
            "--now",
            "2026-12-19T12:00:00Z",
        ]
    )
    assert code == EXIT_OK
    out = tmp_path / "subscriptions.json"
    out.write_text(capsys.readouterr().out, encoding="utf-8")
    assert main(["validate", "--canonical", str(out)]) == EXIT_OK
    assert len(canonical.loads(out.read_bytes())["podcasts"]) == 2


def test_podcast_id(capsys: pytest.CaptureFixture[str]) -> None:
    assert main(["podcast-id", "https://podnews.net/rss/"]) == EXIT_OK
    assert capsys.readouterr().out.strip() == "9b024349-ccf0-5f69-a609-6b82873eab3c"


def test_unknown_kind_needs_flag(tmp_path: Path) -> None:
    odd = tmp_path / "notes.json"
    odd.write_text("{}", encoding="utf-8")
    with pytest.raises(SystemExit):
        main(["validate", str(odd)])
