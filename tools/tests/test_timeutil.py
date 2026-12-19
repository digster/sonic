"""Unit tests for timestamp reading and writing."""

from __future__ import annotations

from datetime import datetime

import pytest

from sonic_tools.timeutil import canonical_timestamp, format_timestamp, parse_timestamp


@pytest.mark.parametrize(
    ("raw", "canonical"),
    [
        ("2026-12-18T18:03:00Z", "2026-12-18T18:03:00.000Z"),
        ("2026-12-18T18:03:00.5Z", "2026-12-18T18:03:00.500Z"),
        ("2026-12-18T18:03:00.123999Z", "2026-12-18T18:03:00.123Z"),  # truncated, not rounded
        ("2026-12-18T19:03:00+01:00", "2026-12-18T18:03:00.000Z"),
        ("2026-12-31T23:30:00-01:00", "2027-01-01T00:30:00.000Z"),
    ],
)
def test_canonical_timestamp(raw: str, canonical: str) -> None:
    assert canonical_timestamp(raw) == canonical


@pytest.mark.parametrize(
    "raw",
    ["2026-02-30T00:00:00Z", "2026-12-18 18:03:00Z", "2026-12-18T18:03:00", "yesterday", ""],
)
def test_bad_timestamps_are_rejected(raw: str) -> None:
    with pytest.raises(ValueError):
        parse_timestamp(raw)


def test_naive_datetimes_are_refused() -> None:
    with pytest.raises(ValueError, match="naive"):
        format_timestamp(datetime(2026, 12, 18))  # noqa: DTZ001 - the point of the test
