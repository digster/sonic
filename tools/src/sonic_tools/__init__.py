"""Sonic command-line tools.

The package holds the *reference implementation* of the Drive file contract in
``schema/``: the canonical writer, validation and the merge rules. The two apps
do not use this code; they implement the same rules natively and are tested
against the same fixtures. Keeping one runnable implementation here means the
fixtures themselves are checked, so a mistake in an expected output is caught
in CI rather than copied into two codebases.
"""

from importlib.metadata import PackageNotFoundError, version

try:
    __version__ = version("sonic-tools")
except PackageNotFoundError:  # running from a source tree without installation
    __version__ = "0.0.0"

#: Written into the ``generatedBy`` field of every file the tools produce.
GENERATED_BY = f"sonic-tools/{__version__}"
