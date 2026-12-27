# /// script
# requires-python = ">=3.12"
# dependencies = []
#
# # For the type checker only: it checks a script with this header apart from the project.
# [tool.ty.environment]
# extra-paths = ["../../.."]
# ///
"""
verify_review.py
================
Verify .copilot/artifacts/review-report.md exists and follows Guardian's report
structure. Run this gate from the Release Manager BEFORE deciding on
PASS/PASS WITH NOTES/NEEDS WORK/FAIL.

The orchestrator or release-manager persists Guardian's report verbatim. Guardian
is read-only and returns its report inline. This verifier checks structural
completeness; it cannot establish that the review or its evidence is authentic.

Usage (release-manager / orchestrator context):
    uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/guardian/scripts/verify_review.py"

Exit codes:
    0 = Report present and structurally complete
    1 = Report missing or structurally incomplete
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

from skills.verification_result import VerificationResult, write_verification_result  # noqa: E402

MIN_CONTENT_LENGTH = 600

REQUIRED_SECTIONS: tuple[str, ...] = (
    "Scope Audit",
    "Summary",
    "Gate Status",
    "Findings",
    "Strengths",
    "Test Coverage Assessment",
    "TDD Evidence",
    "Documentation Staleness",
    "Impact Proof",
)
FINDING_HEADERS: tuple[str, ...] = (
    "Severity",
    "Category",
    "File",
    "Finding",
    "Remediation",
    "Priority",
)
NUMBERED_FINDING_HEADERS = ("#", *FINDING_HEADERS)
TDD_HEADERS: tuple[str, ...] = ("AC", "Test", "Red", "Green", "Blue")
SEVERITIES = {"critical", "high", "medium", "low", "informational"}
PRIORITIES = {"immediate", "next sprint", "advisory"}

# Gate Status line must declare one of these values (case-insensitive).
VALID_GATE_STATUSES = ("pass", "pass with notes", "needs work", "fail")

# Gate Status lines appear as a heading, bold label, or table cell, for example
# "### Gate Status: PASS", "**Gate Status:** Pass With Notes", "| Gate Status | FAIL |",
# or a bare "### Gate Status" heading followed by a "**Status:** <value>" line.
# Anchoring at line start avoids matching prose that merely mentions Gate Status.
_GATE_STATUS_LINE_RE = re.compile(r"^[ \t#*_|>-]*gate\s+status\b[ \t*_]*[:|]?(.*)$", re.IGNORECASE)
_STATUS_LABEL_RE = re.compile(r"^[ \t*_]*status[ \t*_]*:", re.IGNORECASE)
_HEADING_RE = re.compile(r"^(#{1,6})[ \t]+(.+?)[ \t]*#*[ \t]*$")
_FENCE_RE = re.compile(r"^\s*(`{3,}|~{3,})")
_UNRESOLVED_TEMPLATE_RE = re.compile(r"\{\{[^}]+\}\}")
_TDD_EXEMPTION_RE = re.compile(r"(?im)^\s*TDD:\s*not applicable\s*-\s*\S.{9,}$")


def _clean_status(value: str) -> str:
    """Drop markdown, emoji, and table separators so only the status words remain."""
    first_cell = value.split("|", 1)[0]
    return " ".join(re.sub(r"[^A-Za-z ]+", " ", first_cell).split())


def _strip_noncontent(content: str) -> str:
    """Remove fenced examples and comments so they cannot satisfy report checks."""
    content = re.sub(r"<!--.*?-->", "", content, flags=re.DOTALL)
    lines: list[str] = []
    fence_character: str | None = None
    fence_length = 0

    for line in content.splitlines():
        match = _FENCE_RE.match(line)
        if fence_character is not None:
            if match and match.group(1)[0] == fence_character and len(match.group(1)) >= fence_length:
                fence_character = None
            continue
        if match:
            fence_character = match.group(1)[0]
            fence_length = len(match.group(1))
            continue
        lines.append(line)
    return "\n".join(lines)


def _extract_sections(content: str) -> dict[str, str]:
    """Extract required Markdown sections and their content."""
    lines = content.splitlines()
    headings: list[tuple[int, int, str]] = []
    for index, line in enumerate(lines):
        match = _HEADING_RE.match(line)
        if not match:
            continue
        title = re.split(r"\s*:\s*", match.group(2).strip(), maxsplit=1)[0].strip()
        headings.append((index, len(match.group(1)), title.casefold()))

    sections: dict[str, str] = {}
    required = {section.casefold(): section for section in REQUIRED_SECTIONS}
    for position, (line_index, level, title) in enumerate(headings):
        section_name = required.get(title)
        if section_name is None or section_name in sections:
            continue
        end_index = len(lines)
        for next_index, next_level, _ in headings[position + 1 :]:
            if next_level <= level:
                end_index = next_index
                break
        sections[section_name] = "\n".join(lines[line_index + 1 : end_index]).strip()
    return sections


def _split_table_row(line: str) -> list[str] | None:
    """Split a pipe-delimited Markdown table row."""
    stripped = line.strip()
    if "|" not in stripped:
        return None
    cells = stripped.strip("|").split("|")
    return [cell.strip() for cell in cells]


def _normalize_cell(value: str) -> str:
    """Remove basic Markdown emphasis and code delimiters from a table cell."""
    return re.sub(r"[*_`]", "", value).strip().casefold()


def _find_table_rows(body: str, expected_headers: tuple[str, ...]) -> list[list[str]] | None:
    """Return table data rows when a table has the expected header and separator."""
    expected = [_normalize_cell(header) for header in expected_headers]
    lines = body.splitlines()
    for index, line in enumerate(lines[:-1]):
        header = _split_table_row(line)
        separator = _split_table_row(lines[index + 1])
        if header is None or separator is None:
            continue
        if [_normalize_cell(cell) for cell in header] != expected:
            continue
        if len(separator) != len(expected) or not all(re.fullmatch(r":?-+:?", cell) for cell in separator):
            continue

        rows: list[list[str]] = []
        for row_line in lines[index + 2 :]:
            row = _split_table_row(row_line)
            if row is None:
                break
            rows.append(row)
        return rows
    return None


def _has_explicit_no_findings(body: str) -> bool:
    """Return whether the Findings section explicitly records an empty result."""
    for line in body.splitlines():
        statement = re.sub(r"[*_]", "", line.strip())
        if re.fullmatch(
            r"(?:[-+]\s*)?no findings(?: were (?:identified|found))?(?: in .+)?[.!]?",
            statement,
            re.IGNORECASE,
        ):
            return True
    return False


def _findings_error(body: str) -> str | None:
    """Validate the finding table or explicit no-findings statement."""
    rows = _find_table_rows(body, FINDING_HEADERS)
    numbered_rows = False
    if rows is None:
        rows = _find_table_rows(body, NUMBERED_FINDING_HEADERS)
        numbered_rows = rows is not None
    if _has_explicit_no_findings(body):
        if rows is None or not rows:
            return None
        return "A no-findings statement cannot be combined with finding rows"
    if rows is None or not rows:
        return "Findings must contain the canonical table or an explicit no-findings statement"
    for row_number, row in enumerate(rows, start=1):
        if numbered_rows:
            if len(row) != len(NUMBERED_FINDING_HEADERS) or not row[0].isdigit():
                return f"Finding row {row_number} must provide a numeric row number"
            row = row[1:]
        if len(row) != len(FINDING_HEADERS) or any(not cell for cell in row):
            return f"Finding row {row_number} must provide all six non-empty finding fields"
        if _normalize_cell(row[0]) not in SEVERITIES:
            return f"Finding row {row_number} has an invalid Severity value"
        if _normalize_cell(row[-1]) not in PRIORITIES:
            return f"Finding row {row_number} has an invalid Priority value"
    return None


def _has_valid_tdd_evidence(body: str) -> bool:
    """Check for a populated canonical TDD table or a reasoned exemption."""
    if _TDD_EXEMPTION_RE.search(body):
        return True
    rows = _find_table_rows(body, TDD_HEADERS)
    return bool(rows) and all(len(row) == len(TDD_HEADERS) and all(cell.strip() for cell in row) for row in rows)


def _validate_report(content: str) -> tuple[list[str], list[str], str | None]:
    """Return structural failures, present sections, and the declared gate status."""
    failures: list[str] = []
    if len(content) < MIN_CONTENT_LENGTH:
        failures.append(f"review-report.md is too short (<{MIN_CONTENT_LENGTH} chars)")

    checked_content = _strip_noncontent(content)
    if _UNRESOLVED_TEMPLATE_RE.search(checked_content):
        failures.append("review-report.md contains unresolved template placeholders")
    sections = _extract_sections(checked_content)
    present_sections = [section for section in REQUIRED_SECTIONS if section in sections]
    missing = [section for section in REQUIRED_SECTIONS if section not in sections]
    if missing:
        failures.append(f"missing required section headings: {', '.join(missing)}")

    for section, body in sections.items():
        if section == "Findings":
            error = _findings_error(body)
            if error:
                failures.append(error)
        elif section == "TDD Evidence":
            if not _has_valid_tdd_evidence(body):
                failures.append("TDD Evidence must contain its evidence table or a reasoned exemption")
        elif len(body) < 20:
            failures.append(f"{section} section has insufficient content")

    gate_status = _find_gate_status(checked_content)
    if gate_status is None:
        failures.append("no Gate Status line found")
    elif gate_status.lower() not in VALID_GATE_STATUSES:
        failures.append(f"invalid Gate Status value: {gate_status}")
    return failures, present_sections, gate_status


def _find_gate_status(content: str) -> str | None:
    """Return the normalised gate status value, or None if absent/unparseable."""
    lines = content.splitlines()
    for index, line in enumerate(lines):
        match = _GATE_STATUS_LINE_RE.match(line)
        if not match:
            continue
        value = _clean_status(match.group(1))
        if not value:
            following = next((candidate.strip() for candidate in lines[index + 1 :] if candidate.strip()), "")
            if _STATUS_LABEL_RE.match(following):
                value = _clean_status(_STATUS_LABEL_RE.sub("", following, count=1))
        if value:
            return value
    return None


def build_verification_result(path: Path, failures: list[str]) -> VerificationResult:
    """Translate review-report structural checks into the shared result contract."""
    failed = bool(failures)
    return VerificationResult(
        check="guardian_review_report",
        status="fail" if failed else "pass",
        executed=True,
        discovered=1,
        passed=0 if failed else 1,
        failed=1 if failed else 0,
        exit_code=1 if failed else 0,
        evidence=failures or [f"Validated {path}"],
        finding_codes=["GUARDIAN_REVIEW_INVALID"] if failed else [],
    )


def _write_result_or_exit(path: Path | None, result: VerificationResult) -> None:
    """Write an optional result, using exit 2 for publication failures."""
    if path is None:
        return
    try:
        write_verification_result(path, result)
    except OSError as exc:
        print(f"ERROR: cannot write verification result to {path}: {exc}", file=sys.stderr)
        sys.exit(2)


def main() -> None:
    parser = argparse.ArgumentParser(description="Verify Guardian review report")
    parser.add_argument(
        "--artifacts-dir",
        type=Path,
        default=Path(".copilot/artifacts"),
        help="Directory containing review-report.md (default: .copilot/artifacts)",
    )
    parser.add_argument(
        "--json-output",
        type=Path,
        help="Write the canonical verification result JSON to this path.",
    )
    args = parser.parse_args()

    path = args.artifacts_dir / "review-report.md"
    print("Guardian Review Report Verification")
    print("=" * 60)
    print(f"Path: {path.resolve()}")

    if not path.exists():
        failures = ["review-report.md does not exist"]
        _write_result_or_exit(args.json_output, build_verification_result(path, failures))
        print("[x] FAILED: review-report.md does not exist.")
        print(
            "   The orchestrator or release-manager must persist Guardian's inline report "
            "to .copilot/artifacts/review-report.md."
        )
        sys.exit(1)

    try:
        content = path.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as exc:
        result = VerificationResult(
            check="guardian_review_report",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=[f"cannot read review-report.md: {exc}"],
            finding_codes=["GUARDIAN_REVIEW_INPUT_ERROR"],
        )
        _write_result_or_exit(args.json_output, result)
        print(f"ERROR: cannot read review-report.md: {exc}", file=sys.stderr)
        sys.exit(2)

    failures, present_sections, gate_status_raw = _validate_report(content)

    result = build_verification_result(path, failures)
    _write_result_or_exit(args.json_output, result)

    if failures:
        for failure in failures:
            print(f"[x] FAILED: {failure}.")
        print("   Complete the required report sections and correct the listed structural issues.")
        sys.exit(1)

    print(
        f"[+] PASSED: review report present ({len(content)} chars, "
        f"{len(present_sections)} sections, gate: {gate_status_raw})."
    )
    sys.exit(0)


if __name__ == "__main__":
    main()
