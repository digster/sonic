"""The ``spotify-import`` subcommand (implemented in the import task)."""

from __future__ import annotations

import argparse
from collections.abc import Callable


def register(
    sub: argparse._SubParsersAction, commands: dict[str, Callable[[argparse.Namespace], int]]
) -> None:
    """Add the subcommand to the parser."""
