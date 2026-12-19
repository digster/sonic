"""Merge behaviour not covered by the shared fixtures."""

from __future__ import annotations

import pytest

from sonic_tools.kinds import Kind
from sonic_tools.merge import merge
from sonic_tools.timeutil import parse_timestamp

NOW = parse_timestamp("2026-12-19T12:00:00Z")
HDR = {"schemaVersion": 1, "updatedAt": "2026-12-19T11:00:00.000Z", "generatedBy": "test/1"}


def test_history_years_must_agree() -> None:
    local = {**HDR, "year": 2026, "entries": []}
    remote = {**HDR, "year": 2025, "entries": []}
    with pytest.raises(ValueError, match="year"):
        merge(Kind.HISTORY, local, remote, now=NOW)


def test_both_sides_missing_gives_an_empty_file_to_upload() -> None:
    result = merge(Kind.SUBSCRIPTIONS, None, None, now=NOW)
    assert result.document == {"schemaVersion": 1, "podcasts": [], "removed": []}
    assert result.upload_needed is True
    assert result.guard is None


def test_merge_does_not_modify_its_inputs() -> None:
    record = {"id": "9b024349-ccf0-5f69-a609-6b82873eab3c", "feedUrl": "https://podnews.net/rss"}
    local = {**HDR, "podcasts": [{**record, "changedAt": "2026-12-01T08:00:00Z"}], "removed": []}
    snapshot = repr(local)
    merge(Kind.SUBSCRIPTIONS, local, None, now=NOW)
    assert repr(local) == snapshot
