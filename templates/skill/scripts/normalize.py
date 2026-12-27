#!/usr/bin/env python3
# /// script
# requires-python = ">=3.12"
# dependencies = []
# ///
"""Provide a deterministic operation for the canonical skill template."""

from __future__ import annotations

import argparse
import sys


def normalize(value: str) -> str:
    """Collapse whitespace into a stable single-space representation."""
    return " ".join(value.split())


def main() -> int:
    """Normalize one command-line value."""
    parser = argparse.ArgumentParser(description="Normalize whitespace deterministically.")
    parser.add_argument("value")
    args = parser.parse_args()
    sys.stdout.write(f"{normalize(args.value)}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
