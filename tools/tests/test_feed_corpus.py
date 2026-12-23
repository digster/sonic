"""The feed corpus in fixtures/feeds: every case, plus hand-written expectations.

The expected JSON files were produced by the reference reader and reviewed. The
assertions below restate, by hand, what each case is for, so a wrong expected
file fails here instead of being copied into both apps.
"""

from __future__ import annotations

import json

import pytest
from jsonschema import Draft202012Validator

from sonic_tools import canonical
from sonic_tools.feeds.reader import read_to_json
from sonic_tools.paths import repo_root

CORPUS = repo_root() / "fixtures" / "feeds"
CASES = CORPUS / "cases"
MANIFEST = json.loads((CASES / "manifest.json").read_text(encoding="utf-8"))["cases"]
NORMALISED = Draft202012Validator(
    json.loads((CORPUS / "normalised.schema.json").read_text(encoding="utf-8"))
)


def expected(name: str) -> dict:
    return json.loads((CASES / f"{name}.json").read_text(encoding="utf-8"))


def by_key(name: str) -> dict[str, dict]:
    return {item["key"]: item for item in expected(name)["items"]}


@pytest.mark.parametrize("case", MANIFEST, ids=[c["name"] for c in MANIFEST])
def test_case_matches_expected_output(case: dict) -> None:
    data = (CASES / case["feed"]).read_bytes()
    want = (CASES / case["expected"]).read_text(encoding="utf-8")
    assert canonical.dumps(read_to_json(data, case["feedUrl"])) == want


@pytest.mark.parametrize("case", MANIFEST, ids=[c["name"] for c in MANIFEST])
def test_expected_output_fits_the_schema(case: dict) -> None:
    errors = list(NORMALISED.iter_errors(expected(case["name"])))
    assert not errors, [e.message for e in errors]


def test_every_case_file_is_listed() -> None:
    listed = {c["feed"] for c in MANIFEST} | {c["expected"] for c in MANIFEST}
    on_disk = {p.name for p in CASES.iterdir() if p.name != "manifest.json"}
    assert listed == on_disk


DATES = {
    "date-rfc822-plus-zero": "2026-12-15T12:00:00.000Z",
    "date-rfc822-minus-offset": "2026-12-15T12:00:00.000Z",
    "date-rfc822-gmt": "2026-12-15T12:00:00.000Z",
    "date-rfc822-edt": "2026-12-15T12:00:00.000Z",
    "date-rfc822-pst": "2026-12-15T12:00:00.000Z",
    "date-rfc822-ut": "2026-12-15T12:00:00.000Z",
    "date-rfc822-z": "2026-12-15T12:00:00.000Z",
    "date-rfc822-unknown-zone": "2026-12-15T12:00:00.000Z",
    "date-rfc822-no-zone": "2026-12-15T12:00:00.000Z",
    "date-rfc822-colon-offset": "2026-12-15T12:00:00.000Z",
    "date-single-digit-day": "2026-12-05T12:00:00.000Z",
    "date-no-weekday": "2026-12-15T12:00:00.000Z",
    "date-wrong-weekday": "2026-12-15T12:00:00.000Z",
    "date-no-comma": "2026-12-15T12:00:00.000Z",
    "date-full-month": "2026-12-15T12:00:00.000Z",
    "date-lowercase-month-sept": "2026-09-15T12:00:00.000Z",
    "date-no-seconds": "2026-12-15T12:00:00.000Z",
    "date-two-digit-year-26": "2026-12-15T12:00:00.000Z",
    "date-two-digit-year-99": "1999-12-15T12:00:00.000Z",
    "date-extra-spaces": "2026-12-15T12:00:00.000Z",
    "date-crosses-midnight": "2027-01-01T01:30:00.000Z",
    "date-iso-utc": "2026-12-15T12:00:00.000Z",
    "date-iso-offset-fraction": "2026-12-15T12:00:00.123Z",
    "date-iso-date-only": "2026-12-15T00:00:00.000Z",
    "date-impossible-date": None,
    "date-hour-24": None,
    "date-leap-second": None,
    "date-unknown-month": None,
    "date-trailing-words": None,
    "date-words": None,
    "date-empty": None,
    "date-arabic-indic-digits": None,
    "date-missing": None,
}

DURATIONS = {
    "duration-seconds": 2389,
    "duration-hms": 2614,
    "duration-h-single-digit": 3723,
    "duration-ms": 2614,
    "duration-ms-over-99-minutes": 7507,
    "duration-m-single-digit": 307,
    "duration-short-seconds": 45,
    "duration-fraction": 2389,
    "duration-hms-fraction": 2389,
    "duration-single-digit-parts": 3723,
    "duration-padded": 2389,
    "duration-seconds-over-59": None,
    "duration-minutes-over-59": None,
    "duration-zero": None,
    "duration-zero-hms": None,
    "duration-too-large": None,
    "duration-iso-8601": None,
    "duration-words": None,
    "duration-negative": None,
    "duration-four-parts": None,
    "duration-empty": None,
    "duration-arabic-indic-digits": None,
    "duration-missing": None,
}


def test_dates() -> None:
    assert {k: i["publishedAt"] for k, i in by_key("dates").items()} == DATES


def test_durations() -> None:
    assert {k: i["durationSec"] for k, i in by_key("durations").items()} == DURATIONS


def test_keys() -> None:
    result = expected("keys")
    assert [(i["key"], i["guid"]) for i in result["items"]] == [
        ("ep-1", "ep-1"),
        ("ep-2", "ep-2"),
        ("https://keys.example.com/episodes/3", "https://keys.example.com/episodes/3"),
        ("https://media.example.com/keys/4.mp3", None),
        ("https://media.example.com/keys/5.mp3", None),
        ("EP-1", "EP-1"),
        ("ep-11", "ep-11"),
    ]
    assert result["skipped"] == [
        {"index": 6, "reason": "no-key"},
        {"index": 7, "reason": "no-key"},
        {"index": 8, "reason": "duplicate-key"},
        {"index": 9, "reason": "duplicate-key"},
    ]


def test_text() -> None:
    result = expected("text")
    assert result["feed"]["title"] == "Text Test"
    assert result["feed"]["author"] == "Smith & Jones"
    titles = {k: i["title"] for k, i in by_key("text").items()}
    assert titles == {
        "t1": "Padded and folded title",
        "t2": "Rock & Roll \u2013 it\u2019s back",
        "t3": "Tom &amp; Jerry&nbsp;forever &#0;",
        "t4": "Bold move and a footnote",
        "t5": "Split CDATA and text",
        # Café, coffee, headphones, Hebrew "shalom", Arabic "marhaba", a no-break space.
        "t6": "Caf\u00e9 \u2615 \U0001f3a7 \u05e9\u05dc\u05d5\u05dd "
        "\u0645\u0631\u062d\u0628\u0627\u00a0end",
        "t7": "From itunes:title",
        "t8": "Empty title, so itunes:title",
        "t9": None,
        "t10": "Escaped HTML description",
        "t11": "Empty content:encoded",
        "t12": "Summary only",
        "t13": "First title",
    }
    descriptions = {k: i["description"] for k, i in by_key("text").items()}
    assert descriptions["t10"] == "<p>Hello &amp; welcome</p>"
    assert descriptions["t11"] == "<p>From description.</p>"
    assert descriptions["t12"] == "From itunes:summary."


def test_itunes_values() -> None:
    result = expected("itunes-values")
    assert (result["feed"]["explicit"], result["feed"]["type"]) == (False, "serial")
    rows = {
        k: (i["explicit"], i["episodeType"], i["season"], i["episode"])
        for k, i in by_key("itunes-values").items()
    }
    assert rows == {
        "v1": (True, "bonus", 7, 12),
        "v2": (True, "trailer", None, None),
        "v3": (True, None, None, None),
        "v4": (False, "full", 0, None),
        "v5": (False, None, None, None),
        "v6": (False, None, None, None),
        "v7": (None, None, None, None),
        "v8": (None, None, None, None),  # Arabic-Indic digits are not digits here
    }


def test_enclosures() -> None:
    enc = {k: i["enclosure"] for k, i in by_key("enclosures").items()}
    base = "https://media.example.com/enc"
    assert enc == {
        "e1": {"url": f"{base}/1.mp3", "type": "audio/mpeg", "length": 5000},
        "e2": {"url": f"{base}/2.mp3", "type": "audio/mpeg", "length": None},
        "e3": {"url": f"{base}/3.mp3", "type": "audio/mp3", "length": None},
        "e4": {"url": f"{base}/4.mp3", "type": None, "length": None},
        "e5": {"url": "http://media.example.com/enc/5.mp3", "type": "audio/mpeg", "length": 5},
        "e6": {"url": "HTTPS://media.example.com/enc/6.mp3", "type": "audio/mpeg", "length": 6},
        "e7": {"url": f"{base}/7.mp3", "type": "audio/mpeg", "length": 7},
        "e8": None,
        "e9": None,
        "e10": None,
        "e11": {"url": f"{base}/11.mp3", "type": "audio/mpeg", "length": None},
    }


def test_typical_traps() -> None:
    result = expected("typical")
    feed = result["feed"]
    assert feed["title"] == "Harbour Lights"  # not the <image><title>
    assert feed["link"] == "https://harbourlights.example.com/"  # not the atom:link
    assert (
        feed["imageUrl"] == "https://cdn.example.com/harbour/cover-3000.jpg"
    )  # itunes:image first
    assert feed["id"] == "c3b1a2d4-5e6f-5a7b-8c9d-0e1f2a3b4c5d"
    first, second, trailer = result["items"]
    assert first["description"].endswith("Notes</a></p>")  # content:encoded wins
    assert (first["durationSec"], first["season"], first["episode"]) == (2614, 2, 12)
    assert first["publishedAt"] == "2026-12-15T05:00:00.000Z"
    assert first["enclosure"]["url"] == "https://media.example.com/harbour/12.mp3?source=feed"
    assert second["publishedAt"] == "2026-12-08T05:00:00.000Z"
    assert (trailer["episodeType"], trailer["durationSec"], trailer["episode"]) == (
        "trailer",
        90,
        None,
    )


def test_namespaces_match_by_uri() -> None:
    result = expected("namespace-variants")
    assert result["feed"]["author"] == "Namespace Fans"  # not the look-alike "itunes" prefix
    assert result["feed"]["type"] == "serial"
    (item,) = result["items"]
    assert (item["durationSec"], item["episode"]) == (720, 1)
    assert item["description"] == "<p>Found through the content namespace.</p>"
    assert item["chaptersUrl"] == "https://media.example.com/prefix/1.json"


def test_podcasting_2() -> None:
    result = expected("podcasting-2")
    assert result["feed"]["podcastGuid"] == "A1B2C3D4-E5F6-5A7B-9C8D-0E1F2A3B4C5D"
    assert result["feed"]["id"] == "a1b2c3d4-e5f6-5a7b-9c8d-0e1f2a3b4c5d"
    (item,) = result["items"]
    assert [t["url"].rsplit("/", 1)[1] for t in item["transcripts"]] == [
        "40.srt",
        "40.vtt",
        "40.json",
    ]
    assert item["transcripts"][1] == {
        "url": "https://media.example.org/ow/40.vtt",
        "type": "text/vtt",
        "language": "en",
        "rel": None,
    }
    assert item["publishedAt"] == "2026-12-18T20:00:00.000Z"


def test_people_and_support() -> None:
    result = expected("people-and-support")
    feed = result["feed"]
    assert feed["people"] == [
        {
            "name": "Ada & Co",
            "role": "host",
            "link": "https://slowlathe.example.org/ada",
            "imageUrl": "https://slowlathe.example.org/ada.jpg",
        },
        {"name": "Ben Example", "role": "host", "link": None, "imageUrl": None},
        {"name": "Cleo Example", "role": "audio editor", "link": None, "imageUrl": None},
    ]
    assert feed["funding"] == [
        {"url": "https://slowlathe.example.org/support", "text": "Support the show!"},
        {"url": "https://slowlathe.example.org/shirts", "text": None},
    ]
    assert feed["podroll"] == [
        {"feedUrl": "https://feeds.example.org/copper.xml", "title": None},
        {"feedUrl": "https://feeds.example.org/tin.xml", "title": "Tin & Zinc"},
    ]
    guest, plain = result["items"]
    assert [(p["name"], p["role"]) for p in guest["people"]] == [
        ("Ada Example", "host"),
        ("Dan Example", "guest"),
    ]
    assert guest["funding"] == [
        {"url": "https://slowlathe.example.org/two", "text": "Back this episode"}
    ]
    assert (plain["people"], plain["funding"]) == ([], [])


def test_channel_fallbacks() -> None:
    feed = expected("channel-fallbacks")["feed"]
    assert feed == {
        "id": feed["id"],
        "podcastGuid": None,
        "title": None,
        "author": "Plain Author",
        "description": "Described by itunes:summary.",
        "link": None,
        "imageUrl": "https://cdn.example.com/fallbacks/cover.png",
        "language": "en-US",
        "explicit": None,
        "type": None,
        "newFeedUrl": "https://feeds.example.net/fallbacks.xml",
        "people": [],
        "funding": [],
        "podroll": [],
    }


@pytest.mark.parametrize(
    ("name", "show", "episode"),
    [
        ("latin-1", "Caf\u00e9 Espa\u00f1ol", "Ni\u00f1o, \u00fcber, gar\u00e7on"),
        (
            "windows-1252",
            "Smart \u2018Quotes\u2019",
            "It\u2019s \u20ac5 \u2013 a \u201cdeal\u201d",
        ),
        ("no-declaration", "Sans d\u00e9claration", "Gr\u00fc\u00dfe aus K\u00f6ln"),
        ("bom-and-whitespace", "Leading Blank Lines", "Still read"),
        ("utf-16", "Wide Characters", "Two bytes each: \u00fc \U0001f3a7"),
    ],
)
def test_encodings(name: str, show: str, episode: str) -> None:
    result = expected(name)
    assert result["feed"]["title"] == show
    assert result["items"][0]["title"] == episode


def test_line_endings() -> None:
    first, second = expected("crlf-line-endings")["items"]
    assert first["description"] == "Line one\nLine two\nLine three"
    assert second["description"] == "Before\rAfter"  # &#13; is a character, not a line ending


def test_decoding_is_the_readers_job() -> None:
    result = expected("shift-jis")
    assert result["feed"]["title"] == "\u65e5\u672c\u8a9e\u306e\u30c6\u30b9\u30c8\u756a\u7d44"
    controls = expected("control-characters")
    assert controls["feed"]["title"] == "Stray Controls"
    assert controls["items"][0]["title"] == "Backspace and tab"
    assert controls["items"][0]["description"] == "Pasted from a word processor."


def test_large_feed_keeps_document_order() -> None:
    items = expected("large")["items"]
    assert len(items) == 400
    assert [i["episode"] for i in items] == list(range(400, 0, -1))


@pytest.mark.parametrize(
    ("name", "error"),
    [
        ("error-truncated", "not-xml"),
        ("error-empty", "not-xml"),
        ("error-html-page", "not-xml"),
        ("error-undefined-entity", "not-xml"),
        ("error-invalid-utf8", "not-xml"),
        ("error-entity-expansion", "not-xml"),
        ("error-xhtml", "not-rss"),
        ("error-atom", "not-rss"),
        ("error-no-channel", "not-rss"),
        ("error-unknown-encoding", "not-xml"),
        ("error-forbidden-character-reference", "not-xml"),
    ],
)
def test_errors(name: str, error: str) -> None:
    assert expected(name) == {"error": error}


def test_minimal_feed_id_comes_from_the_feed_url() -> None:
    from sonic_tools.ids import podcast_guid_for_feed  # noqa: PLC0415

    result = expected("minimal")
    assert result["feed"]["id"] == podcast_guid_for_feed("https://feeds.example.com/minimal.xml")
    assert result["items"][0]["key"] == "https://media.example.com/minimal/1.mp3"
