#!/usr/bin/env python3
"""Parametric version + date stamp updater for The Agent Guild.

Targets every well-known version stamp surface:

* SKILL.md frontmatter ``metadata.version`` / ``metadata.updated``
* Agent / prompt / instruction frontmatter ``version`` / ``updated``
* Body header stamps of the form
  ``> Version: X | Updated: Y | Architect: Karim Bhalwani ...``
  and the PS1-comment variant ``# Version: X | Updated: Y | ...``
* Top-level docs: README badges, ARCHITECTURE.md,
  CORE_PRINCIPLES.md, USER-GUIDE.md, guide/*.md
* Reference templates under ``skills/*/references/*.md``
* The release marker ``.the-agent-guild-version``

Update the project version and lockfile separately with
``uv version <version> --no-sync``.

Usage:
    python update_versions.py                          # uses the release marker
    python update_versions.py --version 2.0 --date "28-December-2026"
    python update_versions.py --dry-run                # report only

Only stamp patterns are touched; prose dates (e.g. research citations) are
preserved because they never match the precise ``Version: X | Updated: Y``
sentinel format.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent

# Stamp sentinel used in body text and PS1 headers. Capture the leading marker
# (``>`` for markdown blockquote or ``#`` for PS1/shell comments) and the trailing
# bar+content (so things like ``| Deps: x, y`` or ``| Phase: PLAN`` survive).
_BODY_STAMP_RE = re.compile(
    r"(?P<marker>^[>#])\s*Version:\s*\d+(?:\.\d+)*\s*\|\s*Updated:\s*[^\|\n]+?\s*\|",
    re.MULTILINE,
)

# Frontmatter scalar replacements (quoted or unquoted).
_FM_VERSION_RE = re.compile(r'^(?P<lead>\s*version:\s*)"?[^"\n]+"?\s*$', re.MULTILINE)
_FM_UPDATED_RE = re.compile(r'^(?P<lead>\s*updated:\s*)"?[^"\n]+"?\s*$', re.MULTILINE)

# README shields.io badge: ![Version](https://img.shields.io/badge/version-12.0-blue)
_README_BADGE_RE = re.compile(r"(!\[Version\]\(https://img\.shields\.io/badge/version-)[\d.]+(-[a-z]+\))")

# Tagline lines like ``**Version:** 8.0`` and ``**Version**: 8.0`` (colon inside
# or outside the bold delimiters - both forms appear in this repo's docs).
_DOC_TAGLINE_VERSION_RE = re.compile(r"(\*\*Version\*\*:\s*|\*\*Version:\*\*\s*)\d+(?:\.\d+)*")
_DOC_TAGLINE_UPDATED_RE = re.compile(r"(\*\*Updated\*\*:\s*|\*\*Updated:\*\*\s*)[\d\-A-Za-z]+(?:-[\d\-A-Za-z]+)*")


def _replace_body_stamp(content: str, version: str, date: str) -> str:
    """Replace ``> Version: ... | Updated: ... |`` and ``# Version: ... | Updated: ... |``."""
    return _BODY_STAMP_RE.sub(
        lambda m: f"{m.group('marker')} Version: {version} | Updated: {date} |",
        content,
    )


def _replace_frontmatter(content: str, version: str, date: str) -> str:
    """Update YAML frontmatter ``version:`` and ``updated:`` fields in-place."""
    fm_match = re.match(r"^---\s*\n(.*?)\n---\s*\n", content, re.DOTALL)
    if not fm_match:
        return content

    front = fm_match.group(1)
    new_front = _FM_VERSION_RE.sub(lambda m: f'{m.group("lead")}"{version}"', front)
    new_front = _FM_UPDATED_RE.sub(lambda m: f'{m.group("lead")}"{date}"', new_front)
    return content.replace(front, new_front, 1)


def _replace_doc_badges_and_taglines(content: str, version: str, date: str) -> str:
    """Update README badges + Markdown taglines used in top-level docs."""
    content = _README_BADGE_RE.sub(rf"\g<1>{version}\g<2>", content)
    content = _DOC_TAGLINE_VERSION_RE.sub(rf"\g<1>{version}", content)
    content = _DOC_TAGLINE_UPDATED_RE.sub(rf"\g<1>{date}", content)
    return content


def _process_markdown(path: Path, version: str, date: str) -> bool:
    """Update a markdown file. Returns True if content changed."""
    text = path.read_text(encoding="utf-8")
    original = text

    text = _replace_frontmatter(text, version, date)
    text = _replace_body_stamp(text, version, date)
    text = _replace_doc_badges_and_taglines(text, version, date)

    if text != original:
        path.write_text(text, encoding="utf-8")
        return True
    return False


def _process_ps1(path: Path, version: str, date: str) -> bool:
    """Update PS1 hook header comments. Returns True if content changed."""
    text = path.read_text(encoding="utf-8")
    new_text = _replace_body_stamp(text, version, date)
    if new_text != text:
        path.write_text(new_text, encoding="utf-8")
        return True
    return False


def _gather_targets(root: Path) -> dict[str, list[Path]]:
    """Collect every file that may carry a version stamp."""
    targets: dict[str, list[Path]] = {
        "skills": sorted(root.glob("skills/**/SKILL.md")),
        "skill_refs": sorted(root.glob("skills/**/references/*.md")),
        "agents": sorted(root.glob("agents/*.agent.md")),
        "instructions": sorted(root.glob("instructions/*.instructions.md")),
        "hooks_ps1": sorted(root.glob("hooks/*.ps1")),
        "hooks_md": sorted(root.glob("hooks/*.md")) + sorted(root.glob("hooks/**/README.md")),
        "githooks_ps1": sorted(root.glob(".githooks/*.ps1")),
        "docs_folder": sorted(root.glob("docs/*.md")),
        "top_docs": [
            root / name
            for name in (
                "README.md",
                "ARCHITECTURE.md",
                "CORE_PRINCIPLES.md",
                "USER-GUIDE.md",
                "PROMPT-CHEATSHEET.md",
                "LLM-MEM-GUIDE.md",
                "SOLO-ADOPTION-GUIDE.md",
                "TEAM-ADOPTION-GUIDE.md",
                "UV-GUIDE.md",
            )
            if (root / name).exists()
        ],
        "guides": sorted(root.glob("guide/*.md")),
    }
    return targets


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--version", help="Version to apply (defaults to the release marker).")
    parser.add_argument("--date", help="Update date to apply (defaults to the release marker).")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument(
        "--root",
        default=str(REPO_ROOT),
        help="Repository root (defaults to script location).",
    )
    args = parser.parse_args()

    root = Path(args.root).resolve()
    marker = root / ".the-agent-guild-version"
    if not marker.is_file():
        parser.error(f"release marker not found: {marker}")
    marker_text = marker.read_text(encoding="utf-8")
    marker_values: dict[str, str] = {}
    for key in ("version", "updated"):
        values = re.findall(rf"(?m)^{key}=([^\r\n]*)", marker_text)
        if len(values) != 1:
            parser.error(f"release marker must contain exactly one {key} entry")
        marker_values[key] = values[0]
    if args.version is None:
        args.version = marker_values["version"]
    if args.date is None:
        args.date = marker_values["updated"]
    if not re.fullmatch(r"\d+(?:\.\d+)*", args.version):
        parser.error("version must be numeric, for example 2.0")
    if not args.date.strip() or "\n" in args.date or "\r" in args.date:
        parser.error("date must be a non-empty single line")

    marker_new = marker_text
    for key, value in (("version", args.version), ("updated", args.date)):
        marker_new = re.sub(rf"(?m)^{key}=[^\r\n]*", lambda _: f"{key}={value}", marker_new)

    targets = _gather_targets(root)

    changed: dict[str, int] = {key: 0 for key in targets}
    changed["release_marker"] = 0
    scanned = 1

    if marker_new != marker_text:
        changed["release_marker"] = 1
        if args.dry_run:
            print(f"  would update: {marker.relative_to(root)}")
        else:
            marker.write_text(marker_new, encoding="utf-8")

    for kind, files in targets.items():
        for path in files:
            if not path.exists():
                continue
            scanned += 1
            if args.dry_run:
                # Read-only dry-run: detect whether changes WOULD apply.
                text = path.read_text(encoding="utf-8")
                temp = _replace_frontmatter(text, args.version, args.date)
                temp = _replace_body_stamp(temp, args.version, args.date)
                temp = _replace_doc_badges_and_taglines(temp, args.version, args.date)
                if temp != text:
                    changed[kind] += 1
                    print(f"  would update: {path.relative_to(root)}")
                continue

            handler = _process_ps1 if path.suffix == ".ps1" else _process_markdown
            if handler(path, args.version, args.date):
                changed[kind] += 1

    print()
    for kind, count in changed.items():
        print(f"  {kind:14s}: {count} file(s)")
    print(f"\nScanned {scanned} files; {sum(changed.values())} changed at version {args.version} ({args.date}).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
