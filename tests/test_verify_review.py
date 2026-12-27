import subprocess
import sys
from pathlib import Path

import pytest


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "skills" / "guardian" / "scripts" / "verify_review.py"

VALID_REPORT = """# Guardian Review Report

## Scope Audit

No spec or plan was available; scope audit was skipped.

## Summary

Reviewed the implementation and relevant tests. One non-blocking test gap remains.

## Gate Status: PASS WITH NOTES

The remaining issue is advisory and does not block this change.

## Findings

| Severity | Category | File | Finding | Remediation | Priority |
| --- | --- | --- | --- | --- | --- |
| **Medium** | Test coverage | src/example.py:10 | An edge case lacks a regression test. | Add a focused boundary test. | **Advisory** |

## Strengths

Inputs are validated before use, and error handling preserves diagnostic context.

## Test Coverage Assessment

The changed behavior has focused tests; the broader suite result is recorded below.

## TDD Evidence

TDD: not applicable - this review covers a documentation-only change.

## Documentation Staleness

No stale documentation was found in the reviewed scope.

## Impact Proof

No shared safety invariant was affected by this documentation-only change.
"""


def _run_verifier(tmp_path: Path, report: str) -> subprocess.CompletedProcess[str]:
    (tmp_path / "review-report.md").write_text(report, encoding="utf-8")
    return subprocess.run(
        [sys.executable, str(SCRIPT), "--artifacts-dir", str(tmp_path)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
    )


def test_complete_review_report_passes_verification(tmp_path: Path) -> None:
    result = _run_verifier(tmp_path, VALID_REPORT)

    assert result.returncode == 0
    assert "PASSED" in result.stdout


def test_long_token_rich_placeholder_report_fails_verification(tmp_path: Path) -> None:
    filler = "Critical High Medium Low placeholder content " * 30
    report = (
        f"## Summary\n\n{filler}\n## Findings\n\n{filler}\n## Strengths\n\n{filler}\n## Gate Status: PASS\n\n{filler}"
    )

    result = _run_verifier(tmp_path, report)

    assert result.returncode == 1
    assert "FAILED" in result.stdout


def test_findings_require_all_canonical_columns(tmp_path: Path) -> None:
    report = (
        VALID_REPORT.replace(
            "| Severity | Category | File | Finding | Remediation | Priority |",
            "| Severity | Category | File | Finding | Remediation |",
        )
        .replace(
            "| --- | --- | --- | --- | --- | --- |",
            "| --- | --- | --- | --- | --- |",
        )
        .replace(
            "| **Medium** | Test coverage | src/example.py:10 | An edge case lacks a regression test. | "
            "Add a focused boundary test. | **Advisory** |",
            "| Medium | Test coverage | src/example.py:10 | An edge case lacks a regression test. | "
            "Add a focused boundary test. |",
        )
    )

    result = _run_verifier(tmp_path, report)

    assert result.returncode == 1
    assert "canonical table" in result.stdout


def test_explicit_no_findings_report_passes_without_severity_tokens(tmp_path: Path) -> None:
    report = VALID_REPORT.replace(
        "| Severity | Category | File | Finding | Remediation | Priority |\n"
        "| --- | --- | --- | --- | --- | --- |\n"
        "| **Medium** | Test coverage | src/example.py:10 | An edge case lacks a regression test. | "
        "Add a focused boundary test. | **Advisory** |",
        "No findings were identified in the reviewed scope.",
    )

    result = _run_verifier(tmp_path, report)

    assert result.returncode == 0


def test_headings_inside_code_fence_do_not_satisfy_report_sections(tmp_path: Path) -> None:
    filler = "Critical High Medium Low placeholder content " * 30
    report = f"""```markdown
## Scope Audit
{filler}
## Summary
{filler}
## Gate Status: PASS
{filler}
## Findings
{filler}
## Strengths
{filler}
## Test Coverage Assessment
{filler}
## TDD Evidence
{filler}
## Documentation Staleness
{filler}
## Impact Proof
{filler}
```"""

    result = _run_verifier(tmp_path, report)

    assert result.returncode == 1
    assert "missing required section headings" in result.stdout


def test_tdd_table_must_contain_evidence_rows(tmp_path: Path) -> None:
    report = VALID_REPORT.replace(
        "TDD: not applicable - this review covers a documentation-only change.",
        "| AC | Test | Red | Green | Blue |\n| --- | --- | --- | --- | --- |\n| | | | | |",
    )

    result = _run_verifier(tmp_path, report)

    assert result.returncode == 1
    assert "TDD Evidence must contain" in result.stdout


def test_unresolved_template_placeholder_fails_verification(tmp_path: Path) -> None:
    result = _run_verifier(tmp_path, f"{VALID_REPORT}\n{{{{FEATURE_NAME}}}}\n")

    assert result.returncode == 1
    assert "unresolved template placeholders" in result.stdout


def test_gate_keeper_findings_table_with_number_column_passes(tmp_path: Path) -> None:
    report = (
        VALID_REPORT.replace(
            "| Severity | Category | File | Finding | Remediation | Priority |",
            "| # | Severity | Category | File | Finding | Remediation | Priority |",
        )
        .replace(
            "| --- | --- | --- | --- | --- | --- |",
            "| --- | --- | --- | --- | --- | --- | --- |",
        )
        .replace(
            "| **Medium** | Test coverage | src/example.py:10 | An edge case lacks a regression test. | "
            "Add a focused boundary test. | **Advisory** |",
            "| 1 | **Medium** | Test coverage | src/example.py:10 | An edge case lacks a regression test. | "
            "Add a focused boundary test. | **Advisory** |",
        )
    )

    result = _run_verifier(tmp_path, report)

    assert result.returncode == 0


def test_ac_002_gate_keeper_template_separator_passes(tmp_path: Path) -> None:
    report = (
        VALID_REPORT.replace(
            "| Severity | Category | File | Finding | Remediation | Priority |",
            "| # | Severity | Category | File | Finding | Remediation | Priority |",
        )
        .replace(
            "| --- | --- | --- | --- | --- | --- |",
            "| - | -------- | -------- | ---- | ------- | ----------- | -------- |",
        )
        .replace(
            "| **Medium** | Test coverage | src/example.py:10 | An edge case lacks a regression test. | "
            "Add a focused boundary test. | **Advisory** |",
            "| 1 | **Medium** | Test coverage | src/example.py:10 | An edge case lacks a regression test. | "
            "Add a focused boundary test. | **Advisory** |",
        )
    )

    result = _run_verifier(tmp_path, report)

    assert result.returncode == 0, result.stdout


@pytest.mark.parametrize("status", ["CONDITIONAL", "BLOCKED", "IN PROGRESS"])
def test_noncanonical_gate_status_fails_verification(tmp_path: Path, status: str) -> None:
    report = VALID_REPORT.replace("PASS WITH NOTES", status)

    result = _run_verifier(tmp_path, report)

    assert result.returncode == 1
    assert "invalid Gate Status" in result.stdout


@pytest.mark.parametrize(
    "example",
    ["```text\n{{EXAMPLE}}\n```", "<!-- {{EXAMPLE}} -->"],
    ids=["fenced-example", "html-comment"],
)
def test_placeholders_in_noncontent_do_not_fail_verification(tmp_path: Path, example: str) -> None:
    result = _run_verifier(tmp_path, f"{VALID_REPORT}\n{example}\n")

    assert result.returncode == 0
