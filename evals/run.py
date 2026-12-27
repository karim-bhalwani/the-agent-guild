"""Run any TAG evaluation: python -m evals.run <name> [options].

Each evaluation lives in evals/<name>/ and exposes SPEC in spec.py. Run
`python -m evals.run <name> --help` for options.
"""

from __future__ import annotations

import importlib
import sys
from pathlib import Path

from evals.common.runner import main as run_main

EVALS_DIR = Path(__file__).resolve().parent


def available_evals() -> list[str]:
    return sorted(path.parent.name for path in EVALS_DIR.glob("*/spec.py"))


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    names = available_evals()
    if not args or args[0] not in names:
        given = args[0] if args else "(none)"
        print(
            f"unknown evaluation {given}; usage: python -m evals.run {{{','.join(names)}}} [options]", file=sys.stderr
        )
        return 2
    module = importlib.import_module(f"evals.{args[0]}.spec")
    return run_main(module.SPEC, args[1:])


if __name__ == "__main__":
    raise SystemExit(main())
