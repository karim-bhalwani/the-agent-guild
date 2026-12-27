# /// script
# requires-python = ">=3.12"
# dependencies = []
#
# # For the type checker only: it checks a script with this header apart from the project.
# [tool.ty.environment]
# extra-paths = ["../../.."]
# ///
"""
verify_spec.py
==============
Verification gate: checks that architect's SPEC.md exists, is not a scaffolded
stub, and contains completed Acceptance Criteria table rows. This structural
check does not establish that the spec or its criteria are correct.

In v9.0 this also enforces the artifact schema version contract: every spec
MUST declare ``spec_schema_version: <int>`` in its YAML frontmatter or as a
top-level ``**Spec Schema Version:** <int>`` field. Downstream consumers
(Guardian, Senior Developer, Data Engineer, AI Engineer) compare against
``SUPPORTED_SPEC_SCHEMA_VERSIONS`` and refuse to operate on unknown versions.

Run this BEFORE handing off to an implementation agent. If the spec is still a
stub, missing, or lacks acceptance criteria, the agent MUST NOT proceed to
handoff.

Usage (agent context):
    uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/architect/scripts/verify_spec.py"
    uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/architect/scripts/verify_spec.py" --specs-dir .copilot/specs

Exit codes:
    0 = SPEC.md present, filled, at a supported schema version, with acceptance criteria
    1 = SPEC.md missing, still a stub, at an unsupported schema version, or without acceptance criteria
    2 = SPEC.md could not be read or the result could not be written
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

# Allow standalone execution from either the repository or installed profile.
_REPO_ROOT = Path(__file__).resolve().parents[3]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from skills.schema_versions import SUPPORTED_SCHEMA_VERSIONS  # noqa: E402
from skills.verification_result import VerificationResult, write_verification_result  # noqa: E402

STUB_MARKER = "**Status:** STUB"
MIN_CONTENT_LENGTH = 800

# Artifact schema versions this verifier accepts. Bump when SPEC.md gains/loses
# a mandatory section. Downstream agents read the same constant via
# ``skills/schema_versions.py`` to keep producer and consumer in sync.
SUPPORTED_SPEC_SCHEMA_VERSIONS = SUPPORTED_SCHEMA_VERSIONS["SPEC.md"]

_FRONTMATTER_RE = re.compile(r"^---\s*\n(.*?)\n---\s*\n", re.DOTALL)
_FM_SCHEMA_RE = re.compile(
    r"^\s*(?P<field>spec_schema_version)\s*:\s*[\"']?(?P<val>\d+)[\"']?\s*$",
    re.MULTILINE,
)
_BODY_SCHEMA_RE = re.compile(
    r"\*\*(?P<label>Spec Schema Version)\*\*\s*:\s*(?P<val>\d+)",
    re.IGNORECASE,
)
_AC_HEADING_RE = re.compile(
    r"^(?P<hashes>#{1,6})\s+(?:\d+(?:\.\d+)*\.?\s+)?Acceptance Criteria\b.*$",
    re.IGNORECASE | re.MULTILINE,
)
_HEADING_RE = re.compile(r"^(?P<hashes>#{1,6})\s+\S", re.MULTILINE)
_AC_ID_RE = re.compile(r"AC-\d{3,}")
_COMMENT_RE = re.compile(r"<!--.*?-->", re.DOTALL)
_FENCED_CODE_RE = re.compile(r"^[ \t]*(`{3,}|~{3,}).*?^[ \t]*\1[ \t]*$", re.MULTILINE | re.DOTALL)
_PLACEHOLDER_RE = re.compile(r"^(?:\[[^\]]+\]|<[^>]+>|[-–—]+|N/?A)$|\b(?:TODO|TBD)\b", re.IGNORECASE)


def _extract_schema_version(content: str) -> int | None:
    """Return the declared schema version, preferring frontmatter, else body."""
    fm = _FRONTMATTER_RE.match(content)
    if fm:
        m = _FM_SCHEMA_RE.search(fm.group(1))
        if m:
            return int(m.group("val"))
    m = _BODY_SCHEMA_RE.search(content)
    if m:
        return int(m.group("val"))
    return None


def _has_acceptance_criteria(content: str) -> bool:
    """Return whether a section contains completed acceptance-criteria table rows."""
    content = _FENCED_CODE_RE.sub("", _COMMENT_RE.sub("", content))
    for heading in _AC_HEADING_RE.finditer(content):
        level = len(heading.group("hashes"))
        body_start = heading.end()
        body_end = len(content)
        for nxt in _HEADING_RE.finditer(content, body_start):
            if len(nxt.group("hashes")) <= level:
                body_end = nxt.start()
                break
        rows = []
        for line in content[body_start:body_end].splitlines():
            cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
            if cells and _AC_ID_RE.fullmatch(cells[0].strip("`")):
                rows.append(cells)
        if rows and all(
            len(row) == 6
            and all(cell and not _PLACEHOLDER_RE.search(cell) for cell in row[1:])
            and row[4].lower() in {"unit", "integration", "e2e"}
            for row in rows
        ):
            return True
    return False


def verify_one(filepath: Path, supported: set[int]) -> tuple[str, str]:
    """Return (status, detail)."""
    if not filepath.exists():
        return "missing", "file not found"
    content = filepath.read_text(encoding="utf-8")
    if STUB_MARKER in content:
        return "stub", "still contains scaffolded stub marker"
    if len(content) < MIN_CONTENT_LENGTH:
        return "stub", f"content shorter than {MIN_CONTENT_LENGTH} chars"
    version = _extract_schema_version(content)
    if version is None:
        return (
            "schema-missing",
            "no spec_schema_version declared",
        )
    if version not in supported:
        return (
            "schema-unsupported",
            f"declared schema version {version}, supported: {sorted(supported)}",
        )
    if not _has_acceptance_criteria(content):
        return (
            "acceptance-missing",
            "no completed Acceptance Criteria table with Given, When, Then, test level, and expected value source",
        )
    return "passed", f"schema v{version}"


def build_verification_result(results: dict[Path, tuple[str, str]]) -> VerificationResult:
    """Translate architect artifact checks into the shared result contract."""
    failed_paths = [path for path, (status, _) in results.items() if status != "passed"]
    passed = len(results) - len(failed_paths)
    evidence = [f"{path}: {status} ({detail})" for path, (status, detail) in results.items()]
    return VerificationResult(
        check="architect_artifacts",
        status="fail" if failed_paths else "pass",
        executed=True,
        discovered=len(results),
        passed=passed,
        failed=len(failed_paths),
        exit_code=1 if failed_paths else 0,
        evidence=evidence,
        finding_codes=["ARCHITECT_ARTIFACT_INVALID"] if failed_paths else [],
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Verify architect spec artifacts")
    parser.add_argument(
        "--specs-dir",
        type=Path,
        default=Path(".copilot/specs"),
        help="Directory containing SPEC.md (default: .copilot/specs)",
    )
    parser.add_argument(
        "--json-output",
        type=Path,
        help="Write the canonical verification result JSON to this path.",
    )
    args = parser.parse_args()

    spec_path = args.specs_dir / "SPEC.md"

    try:
        results = {
            spec_path: verify_one(spec_path, SUPPORTED_SPEC_SCHEMA_VERSIONS),
        }
    except (OSError, UnicodeError) as exc:
        result = VerificationResult(
            check="architect_artifacts",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=[f"cannot read architect artifact: {exc}"],
            finding_codes=["ARCHITECT_ARTIFACT_INPUT_ERROR"],
        )
        if args.json_output is not None:
            try:
                write_verification_result(args.json_output, result)
            except OSError as write_exc:
                print(f"ERROR: cannot write verification result to {args.json_output}: {write_exc}", file=sys.stderr)
                sys.exit(2)
        print(f"ERROR: cannot read architect artifact: {exc}", file=sys.stderr)
        sys.exit(2)
    result = build_verification_result(results)
    if args.json_output is not None:
        try:
            write_verification_result(args.json_output, result)
        except OSError as exc:
            print(f"ERROR: cannot write verification result to {args.json_output}: {exc}", file=sys.stderr)
            sys.exit(2)

    print("Architect Spec Verification")
    print("=" * 60)
    for path, (status, detail) in results.items():
        symbol = {
            "passed": "+",
            "stub": "o",
            "missing": "x",
            "schema-missing": "x",
            "schema-unsupported": "x",
            "acceptance-missing": "x",
        }[status]
        print(f"  [{symbol}] {path}: {status} ({detail})")

    incomplete = [p for p, (s, _) in results.items() if s != "passed"]
    print("=" * 60)
    if not incomplete:
        print("PASSED: SPEC.md meets structural checks; review its content and criteria separately.")
        sys.exit(0)
    else:
        print(
            f"FAILED: {len(incomplete)} of {len(results)} files are incomplete, missing, at an unsupported "
            "schema version, or lack acceptance criteria."
        )
        print(
            "   The architect MUST fill SPEC.md (including spec_schema_version and an Acceptance Criteria "
            "section with AC-NNN IDs) before handing off to implementation."
        )
        sys.exit(1)


if __name__ == "__main__":
    main()
