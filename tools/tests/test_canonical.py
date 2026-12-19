"""Unit tests for the canonical writer and the strict reader."""

from __future__ import annotations

import pytest

from sonic_tools import canonical


@pytest.mark.parametrize(
    ("value", "text"),
    [
        (0, "0"),
        (-0.0, "0"),
        (2.0, "2"),
        (1.2, "1.2"),
        (0.1 + 0.2, "0.30000000000000004"),
        (1e21, "1e+21"),
        (1e20, "100000000000000000000"),
        (1e-7, "1e-7"),
        (1e-6, "0.000001"),
        (-1.5e-10, "-1.5e-10"),
        (5e-324, "5e-324"),
        (2**53 - 1, "9007199254740991"),
        (2**53, "9007199254740992"),
        (10**20, "100000000000000000000"),
        (10**21, "1e+21"),  # an integer literal is written as ECMAScript writes the double
    ],
)
def test_numbers_follow_ecmascript(value: float, text: str) -> None:
    assert canonical.format_number(value) == text


@pytest.mark.parametrize("value", [float("nan"), float("inf"), 2**53 + 1, -(2**53) - 1, 10**400])
def test_unwritable_numbers_are_refused(value: float) -> None:
    with pytest.raises(ValueError, match=r"NaN|representable"):
        canonical.format_number(value)


def test_quote_escapes_only_what_rfc8785_requires() -> None:
    assert canonical.quote('a"b\\c/d\x01\x7f\u2028é') == '"a\\"b\\\\c/d\\u0001\x7f\u2028é"'


def test_lone_surrogate_is_refused() -> None:
    with pytest.raises(ValueError, match="surrogate"):
        canonical.quote("\ud800")


def test_empty_containers_and_final_newline() -> None:
    assert canonical.dumps({"a": [], "b": {}}) == '{\n  "a": [],\n  "b": {}\n}\n'


@pytest.mark.parametrize(
    "text",
    [b'{"a": 1, "a": 2}', b"\xef\xbb\xbf{}", b"[NaN]", b'{"a": Infinity}'],
)
def test_reader_is_strict(text: bytes) -> None:
    with pytest.raises(ValueError):
        canonical.loads(text)
