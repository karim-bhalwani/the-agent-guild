"""Check that commands in shipped guidance work and follow TAG's own rules."""

from __future__ import annotations

import re
import sys
from collections.abc import Iterator
from itertools import pairwise
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
GUIDANCE_DIRS = ("agents", "skills", "instructions")

BASH_DEFAULT_PATTERN = re.compile(r"\$\{[A-Za-z_]\w*:-")
USES_PATTERN = re.compile(r"""\buses:\s*["']?(?P<ref>[^\s"'`]+/[^\s"'`]+)""")
PINNED_PATTERN = re.compile(r"(?:@[0-9a-f]{40}|^docker://[^@]+@sha256:[0-9a-f]{64})$")
# A standalone token only, so paths such as docs/design or /design.md do not match.
DEAD_COMMAND_PATTERN = re.compile(
    r"(?<![\w./}>-])/(?:design|retrospective|doc-garden|pre-mortem|sql-query)(?![\w/-]|\.\w)"
)

PROFILE_EXPRESSION = '"$($env:COPILOT_HOME ?? "$HOME/.copilot")'


def _runs_skill_script_wrongly(line: str) -> bool:
    """True for a skill script run by a repository path, or by python instead of uv run.

    A user's project has no skills folder, and python ignores the packages a script asks for.
    """
    words = line.replace(PROFILE_EXPRESSION, "<copilot-home>").replace("\\", "/").split()
    for previous, word in pairwise(words):
        path = word.strip("`\"'(),;").removesuffix(".").removeprefix("./").rstrip("`\"'")
        if not (
            path.startswith(("skills/", "<copilot-home>/skills/")) and "/scripts/" in path and path.endswith(".py")
        ):
            continue
        command = previous.strip("`\"'(")
        if command in ("python", "python3", "py") or (command == "run" and path.startswith("skills/")):
            return True
    return False


def _check_line(line: str) -> Iterator[str]:
    if BASH_DEFAULT_PATTERN.search(line):
        yield ('bash default expansion is empty in PowerShell. REMEDIATION: use $($env:NAME ?? "fallback").')
    for match in USES_PATTERN.finditer(line):
        ref = match["ref"]
        if not ref.startswith("./") and not PINNED_PATTERN.search(ref):
            yield (f"action is not pinned: {ref}. REMEDIATION: use owner/repo@<40-hex commit SHA>  # vX.Y.Z.")
    for match in DEAD_COMMAND_PATTERN.finditer(line):
        yield (f"TAG ships no {match[0]} command. REMEDIATION: name an agent to select or a skill workflow to request.")
    if _runs_skill_script_wrongly(line):
        yield (
            "skill script does not start from a user's project. REMEDIATION: use "
            f'uv run {PROFILE_EXPRESSION}/skills/<skill>/scripts/<script>.py".'
        )


def find_findings(root: Path) -> list[str]:
    """Return one `path:line: message` entry for each finding under root."""
    findings: list[str] = []
    for folder in GUIDANCE_DIRS:
        for path in sorted((root / folder).rglob("*.md")):
            relative = path.relative_to(root).as_posix()
            lines = path.read_text(encoding="utf-8-sig").splitlines()
            for number, line in enumerate(lines, 1):
                findings.extend(f"{relative}:{number}: {message}" for message in _check_line(line))
    return findings


def main(root: Path = REPO_ROOT) -> int:
    findings = find_findings(root)
    if findings:
        for finding in findings:
            print(f"FAIL: {finding}", file=sys.stderr)
        return 1
    print("PASS: guidance commands")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
