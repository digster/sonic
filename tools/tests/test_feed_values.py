"""Unit tests for the value grammar of the reference feed reader."""

from __future__ import annotations

import pytest

from sonic_tools.feeds import values as v


@pytest.mark.parametrize(
    ("raw", "decoded"),
    [
        ("Tom &amp; Jerry", "Tom & Jerry"),
        ("&amp;amp;", "&amp;"),  # one pass, left to right
        ("&#8217;&#x2019;&#X2019;", "\u2019\u2019\u2019"),
        ("&lt;b&gt; &quot;q&quot; &apos;a&apos;", "<b> \"q\" 'a'"),
        ("&nbsp; &copy;", "&nbsp; &copy;"),  # other named entities stay
        ("&#0; &#xD800; &#x110000;", "&#0; &#xD800; &#x110000;"),  # impossible characters stay
        ("&#65", "&#65"),  # no semicolon, no reference
    ],
)
def test_decode_once(raw: str, decoded: str) -> None:
    assert v.decode_once(raw) == decoded


@pytest.mark.parametrize(
    ("raw", "url"),
    [
        ("https://a.example.com/x?y=1", "https://a.example.com/x?y=1"),
        ("  http://a.example.com/  ", "http://a.example.com/"),
        ("HtTpS://A.example.com", "HtTpS://A.example.com"),
        ("https://a.example.com/a b", None),
        ("//a.example.com/x", None),
        ("ftp://a.example.com/x", None),
        ("https://", None),
        ("", None),
        (None, None),
    ],
)
def test_http_url(raw: str | None, url: str | None) -> None:
    assert v.http_url(raw) == url


def test_line_collapses_xml_whitespace_only() -> None:
    assert v.line(" a \t\r\n b\u00a0c ") == "a b\u00a0c"
    assert v.line(" \n ") is None


@pytest.mark.parametrize(
    ("raw", "number"),
    [
        ("7", 7),
        ("007", 7),
        (" 12 ", 12),
        ("2147483647", 2147483647),
        ("2147483648", None),
        ("-1", None),
        ("1.0", None),
        ("", None),
        (None, None),
        ("١٢", None),
    ],
)
def test_whole_number(raw: str | None, number: int | None) -> None:
    assert v.whole_number(raw) == number


def test_whole_number_can_refuse_zero() -> None:
    assert v.whole_number("0") == 0
    assert v.whole_number("0", zero=False) is None


@pytest.mark.parametrize(
    ("raw", "text"),
    [
        ("Tue, 15 Dec 2026 12:00:00 +2400", None),  # offset hours above 23
        ("Tue, 15 Dec 2026 12:00:00 +0060", None),  # offset minutes above 59
        ("Sat, 01 Jan 0001 00:30:00 +0100", None),  # before year 1 in UTC
        ("Fri, 31 Dec 9999 23:30:00 -0100", None),  # after year 9999 in UTC
        ("2026-02-29", None),  # not a leap year
        ("2028-02-29", "2028-02-29T00:00:00.000Z"),
        ("2026-12-15 12:00:00", "2026-12-15T12:00:00.000Z"),  # space instead of T, no zone
        ("2026-12-15T12:00Z", "2026-12-15T12:00:00.000Z"),  # no seconds
        ("15 Ju 2026 12:00:00", None),  # "ju" is shorter than three letters
        ("15 Mar. 2026 12:00:00", "2026-03-15T12:00:00.000Z"),  # abbreviation dot
    ],
)
def test_feed_date_edges(raw: str, text: str | None) -> None:
    assert v.feed_date_text(raw) == text


def test_month_prefix_must_be_a_real_prefix() -> None:
    assert v.feed_date_text("1 Mayo 2026 00:00") is None
    assert v.feed_date_text("1 May 2026 00:00") == "2026-05-01T00:00:00.000Z"
