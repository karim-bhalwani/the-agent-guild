# /// script
# requires-python = ">=3.12"
# dependencies = []
# ///
"""Validate a completed subagent dispatch package."""

from __future__ import annotations

import argparse
import fnmatch
import os
import posixpath
import re
import stat
from dataclasses import dataclass
from pathlib import Path
from pathlib import PurePosixPath, PureWindowsPath

FIELD_PATTERN = re.compile(r"^\*\*(?P<name>[^*]+)\*\*:\s*(?P<value>.+?)\s*$", re.MULTILINE)
IDENTITY_PATTERN = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{2,127}$")

REQUIRED_FIELDS = (
    "Task ID",
    "Plan ID",
    "Agent",
    "Context Mode",
    "Workspace Mode",
    "Workspace",
    "Allowed Write Paths",
    "Forbidden Paths",
    "Allowed Tools",
    "Credentials",
    "External Side Effects",
    "Verification",
    "Expected Evidence",
)
REQUIRED_SECTIONS = ("Scope In", "Scope Out", "Acceptance Criteria", "Output Contract")
REQUIRED_OUTPUT_TERMS = (
    "task id",
    "plan id",
    "status",
    "workspace",
    "changed files",
    "verification",
    "evidence",
    "concerns",
)
EMPTY_VALUES = {"", "none", "n/a", "not applicable", "unspecified"}
VALID_STATUSES = {"DONE", "DONE_WITH_CONCERNS", "NEEDS_CONTEXT", "BLOCKED"}


@dataclass(frozen=True, slots=True)
class Finding:
    """A stable dispatch-contract validation finding."""

    code: str
    message: str


def _parse_fields(content: str) -> dict[str, str]:
    return {match.group("name").strip(): match.group("value").strip() for match in FIELD_PATTERN.finditer(content)}


def _find_checkout_root(start: Path) -> Path | None:
    """Find the nearest Git checkout root at or above the starting directory."""
    start = start.resolve()
    for candidate in (start, *start.parents):
        if (candidate / ".git").exists():
            return candidate
    return None


def _section_content(content: str, section: str) -> str | None:
    pattern = re.compile(
        rf"^###\s+{re.escape(section)}\s*$\n(?P<body>.*?)(?=^###\s+|\Z)",
        re.MULTILINE | re.DOTALL,
    )
    match = pattern.search(content)
    return match.group("body").strip() if match else None


def _path_problem(path: str, checkout_root: Path) -> str | None:
    """Reject non-relative paths and links that undermine workspace ownership."""
    normalized = path.strip().replace("\\", "/")
    parts = normalized.split("/")
    if (
        not normalized
        or PureWindowsPath(normalized).drive
        or normalized.startswith("/")
        or any(part in {"", ".", ".."} for part in parts)
        or any(char in normalized for char in "*?[]:\0")
    ):
        return "invalid relative path"
    candidate = checkout_root
    try:
        for part in parts:
            candidate = candidate / part
            if candidate.is_symlink() or candidate.is_junction():
                return "linked path"
        if not candidate.resolve().is_relative_to(checkout_root.resolve()):
            return "path outside checkout"
        try:
            metadata = candidate.lstat()
        except FileNotFoundError:
            metadata = None
        if metadata is not None and stat.S_ISREG(metadata.st_mode) and metadata.st_nlink > 1:
            return "hard-linked file"
    except (OSError, RuntimeError, ValueError):
        return "path cannot be resolved"
    return None


def verify_dispatch(path: Path, checkout_root: Path) -> list[Finding]:
    """Return all contract findings for a dispatch package."""
    content = path.read_text(encoding="utf-8")
    fields = _parse_fields(content)
    findings: list[Finding] = []
    checkout_root = checkout_root.resolve()

    for field in REQUIRED_FIELDS:
        if field not in fields:
            findings.append(Finding("DISPATCH_FIELD_MISSING", f"Missing required field: {field}"))

    for section in REQUIRED_SECTIONS:
        if _section_content(content, section) is None:
            findings.append(Finding("DISPATCH_SECTION_MISSING", f"Missing required section: {section}"))

    for field in ("Task ID", "Plan ID"):
        value = fields.get(field)
        if value is not None and not IDENTITY_PATTERN.fullmatch(value):
            findings.append(
                Finding(
                    "DISPATCH_IDENTITY_INVALID",
                    f"{field} must be an immutable correlation ID using letters, digits, '.', '_', or '-'.",
                )
            )

    context_mode = fields.get("Context Mode", "").casefold()
    if context_mode and context_mode not in {"fresh", "inherited"}:
        findings.append(Finding("DISPATCH_CONTEXT_MODE_INVALID", "Context Mode must be fresh or inherited."))

    workspace_mode = fields.get("Workspace Mode", "").casefold()
    if workspace_mode and workspace_mode not in {"read-only", "exclusive", "shared-disjoint"}:
        findings.append(
            Finding(
                "DISPATCH_WORKSPACE_MODE_INVALID",
                "Workspace Mode must be read-only, exclusive, or shared-disjoint.",
            )
        )

    allowed_writes = fields.get("Allowed Write Paths", "").casefold()
    allowed_write_paths = [item.strip() for item in fields.get("Allowed Write Paths", "").split(",") if item.strip()]
    if workspace_mode == "read-only" and allowed_writes not in EMPTY_VALUES:
        findings.append(
            Finding(
                "DISPATCH_READ_ONLY_WRITES_ALLOWED",
                "Read-only work must set Allowed Write Paths to none.",
            )
        )

    workspace = fields.get("Workspace", "").casefold()
    if workspace_mode == "exclusive" and workspace in EMPTY_VALUES | {"current", "shared"}:
        findings.append(
            Finding(
                "DISPATCH_EXCLUSIVE_WORKSPACE_INVALID",
                "Exclusive work requires a named branch or worktree, not a shared/current workspace.",
            )
        )

    if workspace_mode == "exclusive" and allowed_writes in EMPTY_VALUES:
        findings.append(
            Finding(
                "DISPATCH_EXCLUSIVE_WRITES_MISSING",
                "Exclusive work requires explicit Allowed Write Paths.",
            )
        )

    if workspace_mode == "shared-disjoint":
        if fields.get("Workspace", "").strip().casefold() in EMPTY_VALUES:
            findings.append(
                Finding(
                    "DISPATCH_SHARED_WORKSPACE_MISSING",
                    "Shared-disjoint work requires the same named workspace in every package.",
                )
            )
        if not allowed_write_paths or allowed_writes in EMPTY_VALUES:
            findings.append(
                Finding(
                    "DISPATCH_SHARED_WRITES_MISSING",
                    "Shared-disjoint work requires explicit file paths.",
                )
            )
        for write_path in allowed_write_paths:
            normalized_path = write_path.replace("\\", "/")
            path_parts = normalized_path.split("/")
            if (
                any(character in write_path for character in "*?[]")
                or normalized_path.startswith("/")
                or re.match(r"^[A-Za-z]:", normalized_path)
                or any(part in {"", ".", ".."} for part in path_parts)
                or write_path.casefold() in EMPTY_VALUES
            ):
                findings.append(
                    Finding(
                        "DISPATCH_SHARED_PATH_NOT_EXACT",
                        f"Shared-disjoint writes require exact relative file paths: {write_path}",
                    )
                )
            elif (problem := _path_problem(normalized_path, checkout_root)) is not None:
                findings.append(
                    Finding(
                        "DISPATCH_SHARED_PATH_LINKED",
                        f"Shared-disjoint path is unsafe ({problem}): {write_path}",
                    )
                )
            elif (checkout_root / normalized_path).is_dir():
                findings.append(
                    Finding(
                        "DISPATCH_SHARED_PATH_IS_DIRECTORY",
                        f"Shared-disjoint writes require file paths, not directories: {write_path}",
                    )
                )

    allowed_tools = fields.get("Allowed Tools", "").casefold()
    tool_entries = {entry.strip() for entry in allowed_tools.split(",")}
    if allowed_tools in EMPTY_VALUES or tool_entries & {"", "*", "all", "any"}:
        findings.append(
            Finding(
                "DISPATCH_TOOLS_UNBOUNDED",
                "Allowed Tools must be an explicit least-privilege list.",
            )
        )

    expected_evidence = fields.get("Expected Evidence", "").casefold()
    if expected_evidence in EMPTY_VALUES:
        findings.append(
            Finding(
                "DISPATCH_EXPECTED_EVIDENCE_MISSING",
                "Expected Evidence must name the direct outputs required for acceptance.",
            )
        )

    if fields.get("Credentials", "").casefold() != "none":
        findings.append(
            Finding(
                "DISPATCH_CREDENTIALS_FORBIDDEN",
                "Workers must not receive credentials; coordinator-owned effects are required.",
            )
        )

    if fields.get("External Side Effects", "").casefold() != "none":
        findings.append(
            Finding(
                "DISPATCH_EXTERNAL_EFFECTS_FORBIDDEN",
                "Workers must not perform external side effects; return the proposed action to the coordinator.",
            )
        )

    verification = fields.get("Verification", "").casefold()
    if verification in EMPTY_VALUES:
        findings.append(
            Finding(
                "DISPATCH_VERIFICATION_MISSING",
                "Verification must name the exact command or check.",
            )
        )

    output_contract = _section_content(content, "Output Contract")
    if output_contract is not None:
        normalized_output = output_contract.casefold()
        missing_terms = [term for term in REQUIRED_OUTPUT_TERMS if term not in normalized_output]
        if missing_terms:
            findings.append(
                Finding(
                    "DISPATCH_OUTPUT_CONTRACT_INCOMPLETE",
                    f"Output Contract is missing: {', '.join(missing_terms)}",
                )
            )

    return findings


def _normalized_workspace(fields: dict[str, str]) -> str:
    """Return a normalized workspace name for cross-package ownership checks."""
    normalized_workspace = fields.get("Workspace", "").strip().replace("\\", "/")
    return posixpath.normpath(normalized_workspace).casefold()


def _normalized_write_paths(fields: dict[str, str]) -> set[str]:
    """Return normalized exact file paths from one dispatch package."""
    paths = fields.get("Allowed Write Paths", "").split(",")
    return {PurePosixPath(path.strip().replace("\\", "/")).as_posix().casefold() for path in paths if path.strip()}


def _write_paths_overlap(left: str, right: str) -> bool:
    """Return whether exact file paths collide or one path is an ancestor of the other."""
    left_parts = PurePosixPath(left).parts
    right_parts = PurePosixPath(right).parts
    return left_parts == right_parts[: len(left_parts)] or right_parts == left_parts[: len(right_parts)]


def verify_dispatch_group(paths: list[Path], checkout_root: Path) -> list[Finding]:
    """Validate a batch of dispatches and reject shared-workspace path collisions."""
    findings: list[Finding] = []
    package_fields: list[tuple[Path, dict[str, str]]] = []
    seen_task_ids: set[str] = set()

    for path in paths:
        findings.extend(verify_dispatch(path, checkout_root))
        fields = _parse_fields(path.read_text(encoding="utf-8"))
        task_id = fields.get("Task ID", "")
        if task_id in seen_task_ids:
            findings.append(Finding("DISPATCH_TASK_ID_DUPLICATE", f"Task ID is repeated in batch: {task_id}"))
        seen_task_ids.add(task_id)
        package_fields.append((path, fields))

    shared_workspaces = {
        _normalized_workspace(fields)
        for _path, fields in package_fields
        if fields.get("Workspace Mode", "").casefold() == "shared-disjoint"
    }
    if len(shared_workspaces) > 1:
        findings.append(
            Finding(
                "DISPATCH_SHARED_WORKSPACE_MISMATCH",
                "All shared-disjoint packages in one batch must name the same workspace.",
            )
        )

    for index, (left_path, left_fields) in enumerate(package_fields):
        left_mode = left_fields.get("Workspace Mode", "").casefold()
        if left_mode == "read-only":
            continue
        for right_path, right_fields in package_fields[index + 1 :]:
            right_mode = right_fields.get("Workspace Mode", "").casefold()
            if right_mode == "read-only" or _normalized_workspace(left_fields) != _normalized_workspace(right_fields):
                continue
            if left_mode == right_mode == "shared-disjoint":
                left_paths = _normalized_write_paths(left_fields)
                right_paths = _normalized_write_paths(right_fields)
                overlap = {
                    left_path
                    for left_path in left_paths
                    for right_path in right_paths
                    if _write_paths_overlap(left_path, right_path)
                }
                if overlap:
                    findings.append(
                        Finding(
                            "DISPATCH_SHARED_WRITE_OVERLAP",
                            f"{left_path.name} and {right_path.name} both authorize: {', '.join(sorted(overlap))}",
                        )
                    )
            else:
                findings.append(
                    Finding(
                        "DISPATCH_WORKSPACE_REUSED",
                        f"Parallel writers {left_path.name} and {right_path.name} share a workspace without shared-disjoint mode.",
                    )
                )

    return findings


def _matches_allowed_path(path: str, patterns: list[str]) -> bool:
    normalized_path = path.strip().replace("\\", "/")
    if os.name == "nt":
        normalized_path = normalized_path.casefold()
    for pattern in patterns:
        normalized_pattern = pattern.strip().replace("\\", "/")
        if os.name == "nt":
            normalized_pattern = normalized_pattern.casefold()
        if normalized_pattern.endswith("/**") and normalized_path.startswith(normalized_pattern.removesuffix("**")):
            return True
        if fnmatch.fnmatchcase(normalized_path, normalized_pattern):
            return True
    return False


def verify_result(dispatch_path: Path, result_path: Path, checkout_root: Path) -> list[Finding]:
    """Return correlation findings for a worker result and its dispatch."""
    dispatch_fields = _parse_fields(dispatch_path.read_text(encoding="utf-8"))
    result_fields = _parse_fields(result_path.read_text(encoding="utf-8"))
    findings: list[Finding] = []

    required_result_fields = (
        "Task ID",
        "Plan ID",
        "Status",
        "Workspace",
        "Changed Files",
        "Verification",
        "Evidence",
        "Concerns",
    )
    for field in required_result_fields:
        if field not in result_fields:
            findings.append(Finding("DISPATCH_RESULT_FIELD_MISSING", f"Result is missing required field: {field}"))

    for field in ("Task ID", "Plan ID", "Workspace"):
        if field in result_fields and result_fields[field] != dispatch_fields.get(field):
            findings.append(
                Finding(
                    "DISPATCH_RESULT_CORRELATION_MISMATCH",
                    f"Result {field} does not match the dispatch record.",
                )
            )

    status = result_fields.get("Status")
    if status is not None and status not in VALID_STATUSES:
        findings.append(
            Finding(
                "DISPATCH_RESULT_STATUS_INVALID",
                f"Result Status must be one of: {', '.join(sorted(VALID_STATUSES))}.",
            )
        )

    claimed_verification = result_fields.get("Verification")
    if claimed_verification is not None and claimed_verification != dispatch_fields.get("Verification"):
        findings.append(
            Finding(
                "DISPATCH_RESULT_EVIDENCE_MISMATCH",
                "Result Verification does not match the dispatched verification command.",
            )
        )

    evidence = result_fields.get("Evidence", "").casefold()
    if evidence in EMPTY_VALUES:
        findings.append(
            Finding(
                "DISPATCH_RESULT_EVIDENCE_MISSING",
                "Result Evidence must contain direct verification evidence.",
            )
        )

    changed_files = result_fields.get("Changed Files", "")
    workspace_mode = dispatch_fields.get("Workspace Mode", "").casefold()
    if workspace_mode == "read-only" and changed_files.casefold() not in EMPTY_VALUES:
        findings.append(
            Finding(
                "DISPATCH_RESULT_UNAUTHORIZED_WRITE",
                "Read-only result reports changed files.",
            )
        )
    elif changed_files.casefold() not in EMPTY_VALUES:
        allowed_patterns = [
            item.strip() for item in dispatch_fields.get("Allowed Write Paths", "").split(",") if item.strip()
        ]
        forbidden_patterns = [
            item.strip()
            for item in dispatch_fields.get("Forbidden Paths", "").split(",")
            if item.strip().casefold() not in EMPTY_VALUES | {"all other files"}
        ]
        for changed_file in changed_files.split(","):
            normalized = changed_file.strip().replace("\\", "/")
            problem = _path_problem(normalized, checkout_root)
            forbidden = _matches_allowed_path(normalized, forbidden_patterns) or any(
                not any(char in pattern for char in "*?[]")
                and _matches_allowed_path(normalized, [pattern.rstrip("/\\") + "/**"])
                for pattern in forbidden_patterns
            )
            if problem is not None or not _matches_allowed_path(normalized, allowed_patterns) or forbidden:
                findings.append(
                    Finding(
                        "DISPATCH_RESULT_UNAUTHORIZED_WRITE",
                        f"Changed file is unsafe, forbidden, or outside Allowed Write Paths: {changed_file.strip()}",
                    )
                )

    return findings


def main() -> int:
    """Run the dispatch verifier CLI."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "dispatch",
        nargs="+",
        type=Path,
        help="One dispatch package, or all packages in a parallel batch",
    )
    parser.add_argument(
        "--result",
        type=Path,
        help="Optional worker result to correlate with the dispatch package",
    )
    parser.add_argument(
        "--checkout-root",
        type=Path,
        help="Checkout root used to resolve shared-disjoint write paths",
    )
    args = parser.parse_args()

    if args.result is not None and len(args.dispatch) != 1:
        parser.error("--result can be used with exactly one dispatch package")

    checkout_root = args.checkout_root.resolve() if args.checkout_root is not None else _find_checkout_root(Path.cwd())
    if checkout_root is None:
        parser.error("could not find a Git checkout root; pass --checkout-root")
    if not checkout_root.is_dir():
        parser.error(f"checkout root is not a directory: {checkout_root}")
    findings = (
        verify_dispatch(args.dispatch[0], checkout_root)
        if len(args.dispatch) == 1
        else verify_dispatch_group(args.dispatch, checkout_root)
    )
    if not findings and args.result is not None:
        findings.extend(verify_result(args.dispatch[0], args.result, checkout_root))
    if findings:
        for finding in findings:
            print(f"{finding.code}: {finding.message}")
        return 1

    if len(args.dispatch) == 1:
        print(f"PASS: {args.dispatch[0]}")
    else:
        print(f"PASS: {len(args.dispatch)} dispatch packages")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
