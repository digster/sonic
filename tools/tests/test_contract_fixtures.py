"""Run the reference implementation against every contract fixture in schema/.

These tests check the fixtures as much as the code: a wrong expected value in
a fixture fails here before either app copies it.
"""

from __future__ import annotations

from pathlib import Path

import pytest

from sonic_tools import canonical
from sonic_tools.ids import podcast_id, transcript_file
from sonic_tools.kinds import Kind, kind_from_filename
from sonic_tools.merge import Mode, merge
from sonic_tools.paths import fixtures_dir
from sonic_tools.timeutil import parse_timestamp
from sonic_tools.validate import Outcome, validate_bytes
from tests.conftest import load_json

FIXTURES = fixtures_dir()
FILES = load_json(FIXTURES / "files" / "manifest.json")["fixtures"]
CANONICAL = load_json(FIXTURES / "canonical" / "manifest.json")["cases"]
MERGES = load_json(FIXTURES / "merge" / "manifest.json")["cases"]
IDS = load_json(FIXTURES / "ids" / "podcast-id.json")["vectors"]
TRANSCRIPT_FILES = load_json(FIXTURES / "ids" / "transcript-file.json")["vectors"]


@pytest.mark.parametrize("entry", FILES, ids=[e["file"] for e in FILES])
def test_validity_fixture(entry: dict) -> None:
    path = FIXTURES / "files" / entry["file"]
    result = validate_bytes(Kind(entry["kind"]), path.read_bytes(), check_canonical=True)
    assert result.outcome == Outcome(entry["expect"]), result.errors
    if entry["expect"] == "invalid":
        assert result.layer is not None
        assert result.layer.value == entry["layer"]
    if entry["expect"] == "valid":
        assert result.canonical is entry["canonical"]


def test_every_fixture_file_is_listed() -> None:
    listed = {e["file"] for e in FILES}
    on_disk = {
        str(p.relative_to(FIXTURES / "files"))
        for p in (FIXTURES / "files").rglob("*.json")
        if p.name != "manifest.json"
    }
    assert listed == on_disk


def test_fixture_kinds_match_file_names() -> None:
    for entry in FILES:
        assert kind_from_filename(Path(entry["file"]).name) == Kind(entry["kind"])


@pytest.mark.parametrize("case", CANONICAL, ids=[c["expected"] for c in CANONICAL])
def test_canonical_fixture(case: dict) -> None:
    kind = Kind(case["kind"])
    source = (FIXTURES / "canonical" / case["input"]).read_bytes()
    expected = (FIXTURES / "canonical" / case["expected"]).read_bytes()
    assert canonical.write(kind, canonical.loads(source)).encode("utf-8") == expected
    # The expected file is itself canonical: writing it again changes nothing.
    assert canonical.write(kind, canonical.loads(expected)).encode("utf-8") == expected
    # And both are valid files of their kind.
    assert validate_bytes(kind, expected, check_canonical=True).ok


@pytest.mark.parametrize("name", MERGES)
def test_merge_fixture(name: str) -> None:
    case = load_json(FIXTURES / "merge" / name)
    kind = Kind(case["kind"])
    for side in ("local", "remote"):
        if case[side] is not None:
            data = canonical.dumps(case[side]).encode()
            assert validate_bytes(kind, data).outcome is Outcome.VALID, f"{side} is not valid"

    result = merge(
        kind,
        case["local"],
        case["remote"],
        now=parse_timestamp(case["now"]),
        mode=Mode(case["mode"]),
    )
    expected = case["expected"]
    assert canonical.dumps(result.document) == canonical.write(kind, expected["document"])
    assert result.upload_needed is expected["uploadNeeded"]
    assert (result.guard.value if result.guard else None) == expected["guard"]


@pytest.mark.parametrize("name", MERGES)
def test_merge_is_symmetric_for_records(name: str) -> None:
    """Swapping the sides gives the same records in sync mode.

    Only top-level unknown fields and the upload flag depend on which side is
    Drive's, so both devices converge on the same data whoever syncs first.
    """
    case = load_json(FIXTURES / "merge" / name)
    if case["mode"] != Mode.SYNC or case["local"] is None or case["remote"] is None:
        pytest.skip("only meaningful when both sides hold data in sync mode")
    kind = Kind(case["kind"])
    now = parse_timestamp(case["now"])
    forward = merge(kind, case["local"], case["remote"], now=now).document
    backward = merge(kind, case["remote"], case["local"], now=now).document
    strip = {"futureTopLevel"}
    assert {k: v for k, v in forward.items() if k not in strip} == {
        k: v for k, v in backward.items() if k not in strip
    }


@pytest.mark.parametrize("vector", IDS, ids=[v["description"] for v in IDS])
def test_podcast_id_vector(vector: dict) -> None:
    assert podcast_id(vector["feedUrl"], vector.get("feedGuid")) == vector["id"]


@pytest.mark.parametrize("vector", TRANSCRIPT_FILES, ids=[v["file"] for v in TRANSCRIPT_FILES])
def test_transcript_file_vector(vector: dict) -> None:
    assert transcript_file(vector["podcastId"], vector["episodeGuid"]) == vector["file"]
