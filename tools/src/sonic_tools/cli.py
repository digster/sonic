"""``sonic-tools``: one command with a subcommand per job.

Logging goes to stderr: warnings by default, ``-v`` for progress, ``-vv`` for
debugging detail. Results go to stdout so they can be piped.
"""

from __future__ import annotations

import argparse
import logging
import sys
from collections.abc import Callable, Sequence
from pathlib import Path

from sonic_tools import GENERATED_BY, __version__, canonical
from sonic_tools.ids import podcast_id
from sonic_tools.kinds import Kind, history_year_from_filename, kind_from_filename
from sonic_tools.merge import Mode, merge
from sonic_tools.timeutil import format_timestamp, parse_timestamp, utc_now
from sonic_tools.validate import Outcome, validate_bytes

log = logging.getLogger("sonic_tools")

# Exit codes shared by the subcommands.
EXIT_OK = 0
EXIT_INVALID = 1
EXIT_USAGE = 2
EXIT_NEWER = 3

Handler = Callable[[argparse.Namespace], int]
_COMMANDS: dict[str, Handler] = {}


def _setup_logging(verbosity: int) -> None:
    level = {0: logging.WARNING, 1: logging.INFO}.get(verbosity, logging.DEBUG)
    logging.basicConfig(
        level=level,
        format="%(levelname)s %(name)s: %(message)s",
        stream=sys.stderr,
    )


def _kind_for(path: Path, explicit: str | None) -> Kind:
    if explicit:
        return Kind(explicit)
    kind = kind_from_filename(path.name)
    if kind is None:
        raise SystemExit(f"cannot tell the kind of {path.name}; pass --kind")
    return kind


def _cmd_validate(args: argparse.Namespace) -> int:
    """Exit 1 if any file is invalid, else 3 if any is newer, else 0."""
    seen: set[Outcome] = set()
    for path in args.paths:
        kind = _kind_for(path, args.kind)
        result = validate_bytes(
            kind,
            path.read_bytes(),
            file_year=history_year_from_filename(path.name),
            check_canonical=args.canonical,
        )
        if result.ok:
            print(f"ok       {path}")
            continue
        # A valid but non-canonical file counts as invalid for this command.
        outcome = Outcome.NEWER if result.outcome is Outcome.NEWER else Outcome.INVALID
        seen.add(outcome)
        print(f"{outcome.value:<8} {path}")
        for error in result.errors:
            print(f"         {error}")
    if Outcome.INVALID in seen:
        return EXIT_INVALID
    return EXIT_NEWER if Outcome.NEWER in seen else EXIT_OK


def _cmd_format(args: argparse.Namespace) -> int:
    kind = _kind_for(args.path, args.kind)
    text = canonical.write(kind, canonical.loads(args.path.read_bytes()))
    if args.write:
        args.path.write_text(text, encoding="utf-8", newline="\n")
        log.info("rewrote %s", args.path)
    else:
        sys.stdout.write(text)
    return EXIT_OK


def _load_optional(path: Path | None) -> dict | None:
    return None if path is None else canonical.loads(path.read_bytes())


def _cmd_merge(args: argparse.Namespace) -> int:
    kind = Kind(args.kind)
    now = parse_timestamp(args.now) if args.now else utc_now()
    result = merge(
        kind,
        _load_optional(args.local),
        _load_optional(args.remote),
        now=now,
        mode=Mode(args.mode),
    )
    document = {**result.document, "updatedAt": format_timestamp(now), "generatedBy": GENERATED_BY}
    sys.stdout.write(canonical.write(kind, document))
    print(f"upload needed: {result.upload_needed}; guard: {result.guard}", file=sys.stderr)
    return EXIT_OK


def _cmd_podcast_id(args: argparse.Namespace) -> int:
    print(podcast_id(args.feed_url, args.guid))
    return EXIT_OK


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="sonic-tools", description=__doc__)
    parser.add_argument("--version", action="version", version=f"%(prog)s {__version__}")
    parser.add_argument("-v", "--verbose", action="count", default=0, help="more logging")
    sub = parser.add_subparsers(dest="command", required=True)
    kinds = [k.value for k in Kind]

    p = sub.add_parser("validate", help="check Drive files against the contract in schema/")
    p.add_argument("paths", nargs="+", type=Path)
    p.add_argument("--kind", choices=kinds, help="file kind (default: from the file name)")
    p.add_argument("--canonical", action="store_true", help="also require canonical bytes")
    _COMMANDS["validate"] = _cmd_validate

    p = sub.add_parser("format", help="print or rewrite a Drive file in canonical form")
    p.add_argument("path", type=Path)
    p.add_argument("--kind", choices=kinds)
    p.add_argument("--write", action="store_true", help="rewrite the file in place")
    _COMMANDS["format"] = _cmd_format

    p = sub.add_parser("merge", help="merge a local and a remote file as the apps do")
    p.add_argument("--kind", choices=kinds, required=True)
    p.add_argument("--local", type=Path, help="the device's data (omit for none)")
    p.add_argument("--remote", type=Path, help="Drive's file (omit when missing)")
    p.add_argument("--now", help="the current time, RFC 3339 (default: now)")
    p.add_argument("--mode", choices=[m.value for m in Mode], default=Mode.SYNC.value)
    _COMMANDS["merge"] = _cmd_merge

    p = sub.add_parser("podcast-id", help="the id Sonic gives a show")
    p.add_argument("feed_url")
    p.add_argument("--guid", help="the feed's <podcast:guid>, if it has one")
    _COMMANDS["podcast-id"] = _cmd_podcast_id

    _register_extensions(sub)
    return parser


def _register_extensions(sub: argparse._SubParsersAction) -> None:
    """Subcommands that live in their own modules (imported lazily)."""
    from sonic_tools.feeds.cli import register as register_feeds  # noqa: PLC0415
    from sonic_tools.spotify_import.cli import register as register_spotify  # noqa: PLC0415

    register_feeds(sub, _COMMANDS)
    register_spotify(sub, _COMMANDS)


def main(argv: Sequence[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    _setup_logging(args.verbose)
    try:
        return _COMMANDS[args.command](args)
    except (OSError, ValueError) as error:
        log.error("%s", error)
        return EXIT_INVALID


if __name__ == "__main__":
    sys.exit(main())
