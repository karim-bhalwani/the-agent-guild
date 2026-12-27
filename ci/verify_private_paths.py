"""Fail when a tracked text file contains what looks like somebody's real profile path."""

from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
MAX_BYTES = 5 * 1024 * 1024

# One or more slashes, because JSON and Python escape the backslash.
PROFILE_PATTERN = re.compile(
    r"(?:[A-Za-z]:[\\/]+Users[\\/]+|(?<![\w.])/(?:home|Users)/)(?P<name>[A-Za-z0-9](?:[\w.-]*\w)?)"
)
PLACEHOLDERS = frozenset({"example", "name", "public", "runner", "runneradmin", "user", "username", "you"})


def private_paths(text: str) -> list[tuple[int, str]]:
    """Return (line number, account name) for each path under a real-looking account."""
    return [
        (number, match["name"])
        for number, line in enumerate(text.splitlines(), 1)
        for match in PROFILE_PATTERN.finditer(line)
        if match["name"].lower() not in PLACEHOLDERS
    ]


def tracked_files(root: Path) -> list[Path]:
    """Return the files that Git tracks under root."""
    result = subprocess.run(["git", "ls-files", "-z"], cwd=root, check=True, capture_output=True)
    return [root / name for name in result.stdout.decode("utf-8").split("\0") if name]


def find_findings(root: Path) -> list[str]:
    """Return one finding per line. The account name itself is not repeated."""
    findings = []
    for path in tracked_files(root):
        if not path.is_file() or path.is_symlink() or path.stat().st_size > MAX_BYTES:
            continue
        content = path.read_bytes()
        if b"\0" in content:
            continue
        findings.extend(
            f"{path.relative_to(root).as_posix()}:{number}: profile path of a real-looking account. "
            "REMEDIATION: use C:\\Users\\example or /home/example."
            for number, _ in private_paths(content.decode("utf-8", errors="replace"))
        )
    return findings


def main(root: Path = REPO_ROOT) -> int:
    """Print the findings and return the exit code."""
    findings = find_findings(root)
    for finding in findings:
        print(f"FAIL: {finding}", file=sys.stderr)
    if findings:
        return 1
    print("PASS: no private profile paths")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
