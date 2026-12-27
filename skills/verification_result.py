"""Shared machine-readable result contract for deterministic verifiers."""

from __future__ import annotations

import json
import os
import re
import tempfile
from collections.abc import Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import ClassVar, Literal, TypedDict

VerificationStatus = Literal["pass", "warning", "fail", "error", "skipped"]


class VerificationResultPayload(TypedDict):
    """Canonical JSON-compatible verification result payload."""

    check: str
    discovered: int
    evidence: list[str]
    executed: bool
    exit_code: int
    failed: int
    finding_codes: list[str]
    passed: int
    schema_version: int
    status: VerificationStatus


class VerificationResultError(ValueError):
    """Raised when a verification result violates the shared contract."""


@dataclass(frozen=True, slots=True)
class VerificationResult:
    """Describe one verification check and its positive evidence."""

    check: str
    status: VerificationStatus
    executed: bool
    discovered: int
    passed: int
    failed: int
    exit_code: int
    evidence: Sequence[str]
    finding_codes: Sequence[str]

    SCHEMA_VERSION: ClassVar[int] = 1
    VALID_STATUSES: ClassVar[frozenset[str]] = frozenset({"pass", "warning", "fail", "error", "skipped"})
    _FINDING_CODE_PATTERN: ClassVar[re.Pattern[str]] = re.compile(r"^[A-Z][A-Z0-9_-]*$")

    def __post_init__(self) -> None:
        """Reject internally inconsistent or ambiguous results."""
        if not isinstance(self.check, str) or not self.check.strip():
            raise VerificationResultError("check must not be empty")
        if not isinstance(self.status, str) or self.status not in self.VALID_STATUSES:
            raise VerificationResultError(f"status must be one of {sorted(self.VALID_STATUSES)}")
        if not isinstance(self.executed, bool):
            raise VerificationResultError("executed must be a boolean")

        counts = {
            "discovered": self.discovered,
            "passed": self.passed,
            "failed": self.failed,
        }
        for name, value in counts.items():
            if isinstance(value, bool) or not isinstance(value, int) or value < 0:
                raise VerificationResultError(f"{name} must be non-negative")
        if self.passed + self.failed != self.discovered:
            raise VerificationResultError("passed + failed must equal discovered")
        if not self.executed and any(counts.values()):
            raise VerificationResultError("non-executed results must use zero counts")
        if isinstance(self.exit_code, bool) or not isinstance(self.exit_code, int):
            raise VerificationResultError("exit_code must be an integer")
        if self.status == "pass" and self.exit_code != 0:
            raise VerificationResultError("pass status requires exit_code 0")
        if self.status in {"fail", "error"} and self.exit_code == 0:
            raise VerificationResultError(f"{self.status} status requires a nonzero exit_code")
        if self.status == "pass" and self.failed != 0:
            raise VerificationResultError("pass status requires zero failed checks")
        if self.status == "pass" and self.discovered == 0:
            raise VerificationResultError("pass status requires at least one discovered check")
        if self.status == "fail" and self.failed == 0:
            raise VerificationResultError("fail status requires at least one failed check")
        if self.status == "warning" and (not self.executed or self.discovered == 0 or self.failed != 0):
            raise VerificationResultError("warning status requires executed checks with no failures")
        if self.status == "warning" and self.exit_code != 0:
            raise VerificationResultError("warning status requires exit_code 0")
        if self.status == "skipped" and (self.executed or self.exit_code != 0):
            raise VerificationResultError("skipped status requires executed false and exit_code 0")
        if not self.executed and self.status not in {"error", "skipped"}:
            raise VerificationResultError("non-executed results require error or skipped status")
        if (
            isinstance(self.evidence, (str, bytes))
            or not isinstance(self.evidence, Sequence)
            or any(not isinstance(item, str) for item in self.evidence)
        ):
            raise VerificationResultError("evidence must be a sequence of strings")
        if not self.evidence:
            raise VerificationResultError("results require evidence")
        if any(not item.strip() for item in self.evidence):
            raise VerificationResultError("evidence entries must not be empty")
        if (
            isinstance(self.finding_codes, (str, bytes))
            or not isinstance(self.finding_codes, Sequence)
            or any(not isinstance(code, str) for code in self.finding_codes)
        ):
            raise VerificationResultError("finding_codes must be a sequence of strings")
        if len(self.finding_codes) != len(set(self.finding_codes)):
            raise VerificationResultError("finding_codes must be unique")
        invalid_codes = [code for code in self.finding_codes if not self._FINDING_CODE_PATTERN.fullmatch(code)]
        if invalid_codes:
            raise VerificationResultError(f"invalid finding codes: {invalid_codes}")
        if self.status != "pass" and not self.finding_codes:
            raise VerificationResultError("non-pass results require finding codes")

        object.__setattr__(self, "evidence", tuple(self.evidence))
        object.__setattr__(self, "finding_codes", tuple(self.finding_codes))

    def to_dict(self) -> VerificationResultPayload:
        """Return the canonical JSON-compatible representation."""
        return {
            "check": self.check,
            "discovered": self.discovered,
            "evidence": list(self.evidence),
            "executed": self.executed,
            "exit_code": self.exit_code,
            "failed": self.failed,
            "finding_codes": list(self.finding_codes),
            "passed": self.passed,
            "schema_version": self.SCHEMA_VERSION,
            "status": self.status,
        }


def write_verification_result(path: Path, result: VerificationResult) -> None:
    """Write a canonical verification result as deterministic JSON."""
    path.parent.mkdir(parents=True, exist_ok=True)
    payload = f"{json.dumps(result.to_dict(), indent=2, sort_keys=True)}\n"
    temporary_path: Path | None = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w",
            encoding="utf-8",
            dir=path.parent,
            prefix=f".{path.name}.",
            suffix=".tmp",
            delete=False,
        ) as handle:
            temporary_path = Path(handle.name)
            handle.write(payload)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary_path, path)
        temporary_path = None
    finally:
        if temporary_path is not None:
            try:
                temporary_path.unlink(missing_ok=True)
            except OSError:
                pass
