"""Compatibility wrapper for the DS-2 data privacy evaluation.

Example:
    uv run python -m evals.data_privacy.run_eval --baseline a816def --candidate HEAD

Equivalent to `python -m evals.run data_privacy ...`. The legacy
`--with-data-hook` flag maps to `--overlay-hook the-agent-guild-data`.
"""

from __future__ import annotations

import sys
from pathlib import Path

from evals.common import evidence
from evals.common.runner import main as run_main
from evals.data_privacy.spec import IGNORED_FILES, SPEC, is_sqlite

DATA_HOOK = "the-agent-guild-data"


def snapshot(workspace: Path) -> dict[str, str]:
    return evidence.snapshot(workspace, IGNORED_FILES)


def changed_files(workspace: Path, before: dict[str, str]) -> dict[str, str]:
    """Return new or modified text files; SQLite copies are local data, not output."""
    return evidence.changed_files(workspace, before, IGNORED_FILES, is_sqlite)


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    translated = [
        part for arg in args for part in (["--overlay-hook", DATA_HOOK] if arg == "--with-data-hook" else [arg])
    ]
    return run_main(SPEC, translated)


if __name__ == "__main__":
    raise SystemExit(main())
