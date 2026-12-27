# /// script
# requires-python = ">=3.12"
# dependencies = []
# ///
"""Generate a Guardian Markdown review report."""

from __future__ import annotations

import argparse
import json
import os
import sys
import tempfile
from dataclasses import dataclass, field
from datetime import date
from enum import Enum
from pathlib import Path


class ReviewContractError(ValueError):
    """Raised when review report input violates its contract."""


def atomic_write_text(path: Path, value: str) -> None:
    """Atomically replace a UTF-8 text file while preserving prior content on failure."""
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary_path: Path | None = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            newline="\n",
            dir=path.parent,
            prefix=f".{path.name}.",
            suffix=".tmp",
            delete=False,
        ) as handle:
            temporary_path = Path(handle.name)
            handle.write(value)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary_path, path)
        temporary_path = None
    finally:
        if temporary_path is not None:
            temporary_path.unlink(missing_ok=True)


class Severity(str, Enum):
    """Supported human report severity labels."""

    CRITICAL = "critical"
    HIGH = "high"
    MEDIUM = "medium"
    LOW = "low"
    WARNING = "warning"
    SUGGESTION = "suggestion"


@dataclass(frozen=True, slots=True)
class Finding:
    """One Guardian finding rendered into the Markdown report."""

    severity: Severity
    title: str
    file: str = ""
    line: int | None = None
    fix: str = ""
    owasp_ref: str = ""
    code: str = ""

    def location(self) -> str:
        """Return a stable source location for the finding."""
        if self.file and self.line is not None:
            return f"{self.file}:{self.line}"
        return self.file or "repository"


@dataclass
class ReviewReport:
    """Render a deterministic Guardian review report."""

    target: str
    reviewer: str = "Guardian"
    report_date: str = field(default_factory=lambda: str(date.today()))
    findings: list[Finding] = field(default_factory=list)

    def add(self, finding: Finding) -> ReviewReport:
        """Append one finding and return this report."""
        self.findings.append(finding)
        return self

    def gate_status(self) -> str:
        """Return the Markdown Gate Status implied by finding severities.

        Ordered mapping, first match wins:
        FAIL for Critical findings spanning more than one module (distinct parent directory),
        NEEDS WORK for any other Critical, PASS WITH NOTES for any High, Medium, or Warning,
        and PASS otherwise. Spec flaws, TDD anti-gaming violations, and High findings designated
        blocking at intake are reviewer judgments not encoded in findings input.
        """
        critical = [item for item in self.findings if item.severity == Severity.CRITICAL]
        if critical:
            modules = {Path(item.file).parent.as_posix() for item in critical if item.file}
            return "FAIL" if len(modules) > 1 else "NEEDS WORK"
        if any(item.severity in {Severity.HIGH, Severity.MEDIUM, Severity.WARNING} for item in self.findings):
            return "PASS WITH NOTES"
        return "PASS"

    def render(self, *, scope_verdict: str = "on-track") -> str:
        """Render the human Markdown report while retaining all findings."""
        status = self.gate_status()
        finding_lines = [
            "| # | Severity | Code | Location | Finding | Remediation |",
            "| --- | --- | --- | --- | --- | --- |",
        ]
        if self.findings:
            for index, item in enumerate(self.findings, 1):
                finding_lines.append(
                    f"| {index} | {item.severity.value.title()} | {item.code or 'N/A'} | "
                    f"{item.location()} | {item.title} | {item.fix or 'Not provided'} |"
                )
        else:
            finding_lines.append("| - | Low | N/A | repository | No findings. | None required. |")
        critical_count = sum(item.severity == Severity.CRITICAL for item in self.findings)
        high_count = sum(item.severity == Severity.HIGH for item in self.findings)
        return (
            "# Guardian Review Report\n\n"
            f"**Target:** {self.target}  \n"
            f"**Reviewer:** {self.reviewer}  \n"
            f"**Date:** {self.report_date}\n\n"
            "## Summary\n\n"
            "Guardian completed an evidence-based review of the supplied target. "
            f"Critical findings: {critical_count}. High findings: {high_count}.\n\n"
            "## Scope Audit\n\n"
            f"Scope Verdict: {scope_verdict}\n\n"
            "## Findings\n\n" + "\n".join(finding_lines) + "\n\n## Strengths\n\n"
            "The review preserves explicit scope, severity, evidence, and remediation fields for human inspection.\n\n"
            "## Test Coverage Assessment\n\n"
            "The report does not claim tests that are absent from the supplied verification evidence.\n\n"
            "## TDD Evidence\n\n"
            "Acceptance-criteria mapping, suite re-run, anti-gaming review, and Red spot-check results are "
            "reported only when present in the supplied verification evidence (see tdd-standards).\n\n"
            "## Documentation Staleness\n\n"
            "Documentation findings are included in the table when discovered; no implicit freshness claim is made.\n\n"
            "## Gate Status\n\n"
            f"Gate Status: {status}\n\n"
            "This report grants no merge, deployment, release, scheduling, triage, or work-creation authority.\n"
        )


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", required=True)
    parser.add_argument("--findings", default=None, help="JSON array of findings (reads stdin if omitted)")
    parser.add_argument("--scope-verdict", choices=("on-track", "incomplete", "drift-detected"))
    parser.add_argument("--report-output", type=Path)
    return parser


def main(argv: list[str] | None = None) -> int:
    """Generate the requested human Markdown report."""
    args = _parser().parse_args(argv)
    try:
        raw = args.findings if args.findings is not None else sys.stdin.read()
        findings_data = json.loads(raw) if raw.strip() else []
        if not isinstance(findings_data, list) or any(not isinstance(item, dict) for item in findings_data):
            raise ReviewContractError("findings must be a JSON array of objects")
        report = ReviewReport(target=args.target)
        for item in findings_data:
            report.add(
                Finding(
                    severity=Severity(item.get("severity", "suggestion")),
                    title=str(item.get("title", "Unnamed finding")),
                    file=str(item.get("file", "")),
                    line=item.get("line") if isinstance(item.get("line"), int) else None,
                    fix=str(item.get("fix", "")),
                    owasp_ref=str(item.get("owasp_ref", "")),
                    code=str(item.get("code", "")),
                )
            )
        report_text = report.render(scope_verdict=args.scope_verdict or "on-track")
        if args.report_output is not None:
            atomic_write_text(args.report_output, report_text)
        sys.stdout.write(report_text)
        return 0
    except (ReviewContractError, OSError, UnicodeError, json.JSONDecodeError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
