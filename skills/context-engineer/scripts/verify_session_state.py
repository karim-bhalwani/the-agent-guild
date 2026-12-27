# /// script
# requires-python = ">=3.12"
# dependencies = ["pyyaml==6.0.5"]
#
# # For the type checker only: it checks a script with this header apart from the project.
# [tool.ty.environment]
# extra-paths = ["../../.."]
# ///
"""
verify_session_state.py
=======================
Verify .copilot/state/SESSION_STATE.md exists and contains all required
schema sections per skills/context-engineer/references/session_state_schema.md.

Strengthened with Context Pointers
non-emptiness check, explicit Status validity enforcement, and Active Task
description consistency check to reject stub / fabricated session states.

Usage (agent context):
    uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/context-engineer/scripts/verify_session_state.py"

Exit codes:
    0 = File present and schema-conformant
    1 = File missing or non-conformant
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import subprocess
import sys
from pathlib import Path, PureWindowsPath

try:
    import yaml
except ImportError:
    sys.exit(
        "The session state check did not run: it needs pyyaml==6.0.5. Run it with 'uv run', which downloads the "
        "package once. If your network blocks that, ask the user, and report the check as not run."
    )

# Allow running as a standalone script: ensure the repo root (which owns the
# `tests` package) is importable regardless of the current working directory.
_REPO_ROOT = Path(__file__).resolve().parents[3]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from skills.schema_versions import (  # noqa: E402
    CURRENT_SCHEMA_VERSIONS,
    SUPPORTED_SCHEMA_VERSIONS,
)
from skills.verification_result import VerificationResult, write_verification_result  # noqa: E402

_FRONTMATTER_RE = re.compile(r"^---\s*\n(.*?)\n---\s*\n", re.DOTALL)

REQUIRED_SECTIONS = [
    "## Pipeline Position",
    "## Active Task",
    "## Completed Steps",
    "## Pending Steps",
    "## Blockers",
    "## Context Pointers",
    "## Context Cache",
    "## Decisions Made This Session",
    "## Notes for Next Session",
    "## Pipeline Loop",
]

CONTINUITY_SECTIONS = [
    "## Errors, Blockers, and Attempted Fixes",
    "## Open Questions",
    "## Do Not Redo",
]

REQUIRED_HEADERS = [
    "**Last Updated:**",
    "**Last Agent:**",
    "**Status:**",
]

VALID_STATUSES: list[str] = ["active", "paused", "completed", "blocked"]

# Matches a non-empty bullet line inside a section: "- <non-whitespace content>"
_BULLET_LINE_RE = re.compile(r"^\s*-\s+\S", re.MULTILINE)

# Matches the Active Task Description line: "**Description:** <value>"
_DESCRIPTION_RE = re.compile(r"\*\*Description:\*\*\s*(.*)", re.IGNORECASE)
_EVIDENCE_START_RE = re.compile(r"^```yaml continuation-evidence[ \t]*$", re.MULTILINE)
_EVIDENCE_BLOCK_RE = re.compile(r"^```yaml continuation-evidence[ \t]*\r?\n(.*?)^```[ \t]*$", re.MULTILINE | re.DOTALL)


class _UniqueSafeLoader(yaml.SafeLoader):
    def construct_mapping(self, node: yaml.MappingNode, deep: bool = False) -> dict:
        mapping: dict = {}
        for key_node, value_node in node.value:
            key = self.construct_object(key_node, deep=deep)
            if not isinstance(key, str) or key in mapping:
                raise yaml.YAMLError("duplicate or non-string key")
            mapping[key] = self.construct_object(value_node, deep=deep)
        return mapping


def _resolve_evidence_file(ref: str, root: Path) -> Path:
    candidate = Path(ref)
    windows_path = PureWindowsPath(ref)
    if (
        not ref.strip()
        or candidate.is_absolute()
        or windows_path.drive
        or windows_path.root
        or ".." in candidate.parts
        or ".." in windows_path.parts
        or ":" in ref
    ):
        raise ValueError("unsafe artifact path")
    root = root.resolve(strict=True)
    current = root
    for part in candidate.parts:
        current = current / part
        attributes = current.lstat()
        if current.is_symlink() or getattr(attributes, "st_file_attributes", 0) & 0x400:
            raise ValueError("unsafe artifact path")
    resolved = current.resolve(strict=True)
    if not resolved.is_relative_to(root) or not resolved.is_file():
        raise ValueError("unsafe artifact path")
    return resolved


def _git(repo_root: Path, *arguments: str) -> str:
    environment = {key: value for key, value in os.environ.items() if not key.upper().startswith("GIT_")}
    environment.update({"GIT_OPTIONAL_LOCKS": "0", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull})
    result = subprocess.run(
        ["git", "-C", str(repo_root), "-c", "core.fsmonitor=false", "--literal-pathspecs", *arguments],
        check=True,
        capture_output=True,
        text=True,
        encoding="utf-8",
        timeout=10,
        env=environment,
    )
    return result.stdout


def _validate_continuation(path: Path, repo_root: Path) -> list[str]:
    try:
        root = repo_root.resolve(strict=True)
        relative = Path(os.path.abspath(path)).relative_to(root)
        handoff = _resolve_evidence_file(str(relative), root)
        with handoff.open("rb") as stream:
            data = stream.read(1048577)
        if len(data) > 1048576:
            return ["continuation handoff exceeds size limit"]
        content = data.decode("utf-8").replace("\r\n", "\n")
    except ValueError:
        return ["unsafe continuation path"]
    except (OSError, UnicodeError):
        return ["cannot read continuation handoff"]
    matches = _EVIDENCE_BLOCK_RE.findall(content)
    if len(_EVIDENCE_START_RE.findall(content)) != len(matches):
        return ["malformed continuation evidence block"]
    if not matches:
        print("Continuation: legacy handoff; evidence unverified.")
        return []
    if len(matches) != 1:
        return ["multiple continuation evidence blocks"]
    try:
        if any(isinstance(token, (yaml.tokens.AliasToken, yaml.tokens.AnchorToken)) for token in yaml.scan(matches[0])):
            return ["YAML aliases and anchors are not supported"]
        evidence = yaml.load(matches[0], Loader=_UniqueSafeLoader)
    except (yaml.YAMLError, RecursionError):
        return ["malformed continuation evidence"]
    if not isinstance(evidence, dict):
        return ["continuation evidence must be a mapping"]
    valid_work_statuses = {
        "not_started",
        "in_progress",
        "implemented_unverified",
        "verification_failed",
        "review_pending",
        "changes_requested",
        "verified",
        "ready_for_commit",
        "committed",
        "blocked",
        "deferred",
        "not_applicable",
    }
    if not isinstance(evidence.get("work_status"), str) or evidence["work_status"] not in valid_work_statuses:
        return ["invalid continuation work status"]
    commit_status = evidence.get("commit_status")
    if commit_status is not None and commit_status not in ("not_committed", "committed", "unknown"):
        return ["invalid commit status"]
    review_required = evidence.get("review_required")
    if review_required is not None and review_required not in ("yes", "no", "unknown"):
        return ["invalid review requirement"]
    review_status = evidence.get("review_status")
    if review_status is not None and review_status not in (
        "not_required",
        "pending",
        "pass",
        "changes_requested",
        "blocked",
        "unknown",
    ):
        return ["invalid review status"]
    authorization = evidence.get("next_action_requires_authorization")
    if authorization is not None and authorization not in ("yes", "no", "unknown"):
        return ["invalid next-action authorization status"]
    if review_status == "not_required" and review_required != "no":
        return ["review status contradicts review decision"]
    if evidence["work_status"] in ("verified", "ready_for_commit", "committed") and commit_status not in (
        "not_committed",
        "committed",
    ):
        return ["verified work requires an explicit commit status"]
    if evidence.get("work_status") in ("verified", "ready_for_commit", "committed"):
        entries = evidence.get("evidence")
        if not isinstance(entries, list) or not any(
            isinstance(entry, dict)
            and entry.get("kind") == "check"
            and entry.get("status") == "observed"
            and type(entry.get("exit_code")) is int
            and entry["exit_code"] == 0
            and isinstance(entry.get("command"), str)
            and bool(entry["command"].strip())
            for entry in entries
        ):
            return ["verified work requires an observed passing check"]
    entries = evidence.get("evidence", [])
    if not isinstance(entries, list):
        return ["evidence must be a list"]
    is_complete = evidence.get("work_status") in ("verified", "ready_for_commit", "committed")
    if is_complete and review_required not in ("yes", "no"):
        return ["verified work requires an explicit review decision"]
    if review_status == "pass" or (is_complete and review_required == "yes"):
        if (
            review_required != "yes"
            or review_status != "pass"
            or not any(
                isinstance(entry, dict)
                and entry.get("kind") == "review"
                and entry.get("status") == "independently_reviewed"
                and isinstance(entry.get("actor_role"), str)
                and bool(entry["actor_role"].strip())
                and isinstance(entry.get("evidence_ref"), str)
                and bool(entry["evidence_ref"].strip())
                for entry in entries
            )
        ):
            return ["review pass requires independent review evidence"]
        implementer = evidence.get("implementation_actor")
        if (
            not isinstance(implementer, str)
            or not implementer.strip()
            or not any(
                isinstance(entry, dict)
                and entry.get("kind") == "review"
                and entry.get("status") == "independently_reviewed"
                and isinstance(entry.get("actor_role"), str)
                and bool(entry["actor_role"].strip())
                and isinstance(entry.get("evidence_ref"), str)
                and bool(entry["evidence_ref"].strip())
                and isinstance(entry.get("actor_id"), str)
                and bool(entry["actor_id"].strip())
                and entry["actor_id"].strip().casefold() != implementer.strip().casefold()
                for entry in entries
            )
        ):
            return ["review pass requires a distinct reviewer identity"]
    if is_complete and review_required == "no" and review_status != "not_required":
        return ["review status contradicts review decision"]
    for entry in entries:
        if not isinstance(entry, dict):
            return ["evidence entry must be a mapping"]
        if (
            entry.get("status") not in ("reported", "observed", "independently_reviewed")
            or not isinstance(entry.get("claim"), str)
            or not entry["claim"].strip()
        ):
            return ["invalid evidence claim or provenance status"]
        if "exit_code" in entry and type(entry["exit_code"]) is not int:
            return ["invalid evidence exit code"]
        if is_complete and entry.get("kind") == "check":
            if entry.get("status") != "observed" or type(entry.get("exit_code")) is not int:
                return ["verified work includes an unverified check"]
            if entry["exit_code"] != 0:
                return ["verified work includes a failed check"]
            if not isinstance(entry.get("command"), str) or not entry["command"].strip():
                return ["verified check requires a command"]
        ref = entry.get("evidence_ref")
        if ref is None:
            continue
        if not isinstance(ref, str) or not ref.strip():
            return ["invalid artifact path"]
        try:
            artifact = _resolve_evidence_file(ref, repo_root)
            expected_hash = entry.get("sha256")
            if expected_hash is not None:
                if not isinstance(expected_hash, str) or not re.fullmatch(r"[0-9a-f]{64}", expected_hash):
                    return ["invalid evidence artifact hash"]
                with artifact.open("rb") as stream:
                    actual_hash = hashlib.file_digest(stream, "sha256").hexdigest()
                if actual_hash != expected_hash:
                    return ["evidence artifact changed; revalidation required"]
        except ValueError:
            return ["unsafe artifact path"]
        except (OSError, RuntimeError):
            return ["missing or invalid artifact path"]
    if is_complete or review_status == "pass" or commit_status == "committed":
        branch = evidence.get("branch")
        if not isinstance(branch, str) or not branch.strip():
            return ["verified work requires an observed branch"]
        try:
            current_branch = _git(repo_root, "branch", "--show-current").strip()
        except (OSError, subprocess.SubprocessError, UnicodeError):
            return ["cannot verify repository branch; revalidation required"]
        if branch != current_branch:
            return ["branch mismatch; revalidation required"]
        scope = evidence.get("scope")
        if not isinstance(scope, list) or not scope:
            return ["verified work requires scoped file hashes"]
        for item in scope:
            if not isinstance(item, dict):
                return ["invalid scope entry"]
            ref, expected = item.get("path"), item.get("sha256")
            if not isinstance(ref, str) or not isinstance(expected, str) or not re.fullmatch(r"[0-9a-f]{64}", expected):
                return ["invalid scope path or hash"]
            try:
                scope_path = _resolve_evidence_file(ref, repo_root)
                with scope_path.open("rb") as stream:
                    actual = hashlib.file_digest(stream, "sha256").hexdigest()
            except ValueError:
                return ["unsafe artifact path"]
            except (OSError, RuntimeError):
                return ["missing scope file; revalidation required"]
            if actual != expected:
                return ["scope file changed; revalidation required"]
        if evidence.get("commit_status") == "committed" or evidence.get("work_status") == "committed":
            commit = evidence.get("commit_hash")
            if not isinstance(commit, str) or not re.fullmatch(r"(?:[0-9a-f]{40}|[0-9a-f]{64})", commit):
                return ["committed work requires an observed full commit hash"]
            if evidence.get("commit_status") != "committed":
                return ["committed work has inconsistent commit status"]
            try:
                actual_commit = _git(repo_root, "rev-parse", "--verify", f"{commit}^{{commit}}").strip()
                if actual_commit != commit:
                    return ["invalid commit hash; revalidation required"]
                _git(repo_root, "merge-base", "--is-ancestor", commit, "HEAD")
                changed = set(
                    _git(repo_root, "diff-tree", "--root", "--no-commit-id", "--name-only", "-r", "-z", commit).split(
                        "\0"
                    )
                )
                for item in scope:
                    ref = str(item["path"]).replace("\\", "/")
                    if ref not in changed:
                        return ["commit does not contain scoped work"]
                    blob = _git(repo_root, "rev-parse", "--verify", f"{commit}:{ref}").strip()
                    current_blob = _git(repo_root, "hash-object", "--no-filters", "--", ref).strip()
                    if blob != current_blob:
                        return ["committed scope differs from current files"]
            except (OSError, subprocess.SubprocessError, UnicodeError):
                return ["cannot verify commit hash or scoped work"]
        head = evidence.get("head")
        if not isinstance(head, str) or not re.fullmatch(r"(?:[0-9a-f]{40}|[0-9a-f]{64})", head):
            return ["verified work requires an observed full HEAD"]
        try:
            recorded_head = _git(repo_root, "rev-parse", "--verify", f"{head}^{{commit}}").strip()
            current_head = _git(repo_root, "rev-parse", "--verify", "HEAD^{commit}").strip()
            if recorded_head != head:
                return ["invalid recorded HEAD; revalidation required"]
            if current_head != head:
                _git(repo_root, "merge-base", "--is-ancestor", head, "HEAD")
                _git(
                    repo_root,
                    "diff",
                    "--no-ext-diff",
                    "--no-textconv",
                    "--quiet",
                    head,
                    "HEAD",
                    "--",
                    *(str(item["path"]) for item in scope),
                )
        except (OSError, subprocess.SubprocessError, UnicodeError):
            return ["cannot verify recorded HEAD or scope; revalidation required"]
        for entry in entries:
            if entry.get("status") in ("observed", "independently_reviewed") and (
                not isinstance(entry.get("evidence_ref"), str)
                or not isinstance(entry.get("sha256"), str)
                or not re.fullmatch(r"[0-9a-f]{64}", entry["sha256"])
            ):
                return ["verified evidence requires an artifact path and hash"]
        if is_complete:
            print("Continuation: evidence consistent; historical claims are not independently authenticated.")
        else:
            print("Continuation: recorded review or commit evidence consistent; work is not verified.")
    else:
        print("Continuation: work is not verified; do not treat it as complete.")
    return []


def _extract_section_body(content: str, heading: str) -> str:
    """Return the text body between *heading* and the next ## heading (or EOF)."""
    start = content.find(heading)
    if start == -1:
        return ""
    after = content[start + len(heading) :]
    next_heading = re.search(r"^##", after, re.MULTILINE)
    if next_heading:
        return after[: next_heading.start()]
    return after


def _stale_branch_warning(content: str, repo_root: Path) -> str | None:
    """Warn when active work names a branch other than the one checked out.

    This is a hint, not a failure: a resumed session may be about to switch branches, and CI
    checks out no branch at all.
    """
    match = re.search(r"\*\*Branch:\*\*\s*`([^`\s]+)`", _extract_section_body(content, "## Active Task"))
    if match is None:
        return None
    try:
        current = _git(repo_root, "branch", "--show-current").strip()
    except (OSError, subprocess.SubprocessError, UnicodeError):
        return None
    if not current or current == match.group(1):
        return None
    return (
        f"active work names branch '{match.group(1)}', but '{current}' is checked out. "
        "If that work is merged or abandoned, set the status to completed or start a new state file."
    )


def build_verification_result(path: Path, failures: list[str]) -> VerificationResult:
    """Translate session-state checks into the shared result contract."""
    failed = bool(failures)
    return VerificationResult(
        check="session_state",
        status="fail" if failed else "pass",
        executed=True,
        discovered=1,
        passed=0 if failed else 1,
        failed=1 if failed else 0,
        exit_code=1 if failed else 0,
        evidence=failures or [f"Validated {path}"],
        finding_codes=["SESSION_STATE_INVALID"] if failed else [],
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
    parser = argparse.ArgumentParser(description="Verify SESSION_STATE.md")
    parser.add_argument(
        "--state-dir",
        type=Path,
        default=Path(".copilot/state"),
        help="Directory containing SESSION_STATE.md (default: .copilot/state)",
    )
    parser.add_argument(
        "--json-output",
        type=Path,
        help="Write the canonical verification result JSON to this path.",
    )
    parser.add_argument("--continuation", type=Path, help="Validate an existing continuation handoff.")
    parser.add_argument("--repo-root", type=Path, help="Repository root for continuation evidence.")
    args = parser.parse_args()

    path = args.state_dir / "SESSION_STATE.md"
    print("Session State Verification")
    print("=" * 60)
    print(f"Path: {path.resolve()}")

    if not path.exists():
        _write_result_or_exit(args.json_output, build_verification_result(path, ["SESSION_STATE.md does not exist"]))
        print("[x] FAILED: SESSION_STATE.md does not exist.")
        print("   Run scaffold_session_state.py to create it.")
        sys.exit(1)

    try:
        content = path.read_text(encoding="utf-8")
    except (OSError, UnicodeError) as exc:
        result = VerificationResult(
            check="session_state",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=[f"cannot read SESSION_STATE.md: {exc}"],
            finding_codes=["SESSION_STATE_INPUT_ERROR"],
        )
        _write_result_or_exit(args.json_output, result)
        print(f"ERROR: cannot read SESSION_STATE.md: {exc}", file=sys.stderr)
        sys.exit(2)
    failed = False
    failures: list[str] = []
    schema_version: int | None = None

    # --- Frontmatter contract (canonical machine contract) ---
    fm_match = _FRONTMATTER_RE.match(content)
    if not fm_match:
        failures.append("missing YAML frontmatter")
        print(
            "[x] FAILED: SESSION_STATE.md has no YAML frontmatter block."
            "\n   fix: prepend a '---\n<key>: <value>\n---' block with at least"
            " session_state_schema_version, status, and agent."
        )
        failed = True
    else:
        fm_text = fm_match.group(1)
        try:
            frontmatter = yaml.safe_load(fm_text)
            if not isinstance(frontmatter, dict):
                raise yaml.YAMLError("frontmatter must be a mapping")
        except (yaml.YAMLError, RecursionError):
            failures.append("malformed YAML frontmatter")
            print("[x] FAILED: malformed YAML frontmatter.")
            failed = True
        version_match = re.search(r"^\s*session_state_schema_version\s*:\s*(\d+)", fm_text, re.MULTILINE)
        if not version_match:
            failures.append("missing session_state_schema_version")
            print(
                "[x] FAILED: frontmatter is missing 'session_state_schema_version'."
                "\n   fix: add 'session_state_schema_version: "
                f"{CURRENT_SCHEMA_VERSIONS['SESSION_STATE.md']}' to the frontmatter."
            )
            failed = True
        else:
            schema_version = int(version_match.group(1))
            if schema_version not in SUPPORTED_SCHEMA_VERSIONS["SESSION_STATE.md"]:
                failures.append(f"unsupported session_state_schema_version: {schema_version}")
                print(
                    f"[x] FAILED: session_state_schema_version {schema_version} is not supported."
                    f"\n   fix: set it to one of {sorted(SUPPORTED_SCHEMA_VERSIONS['SESSION_STATE.md'])}."
                )
                failed = True

    # --- Existing checks: required sections and headers ---
    required_sections = REQUIRED_SECTIONS + (CONTINUITY_SECTIONS if schema_version == 2 else [])
    missing_sections = [s for s in required_sections if s not in content]
    missing_headers = [h for h in REQUIRED_HEADERS if h not in content]

    if missing_sections:
        failures.append(f"missing sections: {missing_sections}")
        print(f"[x] FAILED: missing sections: {missing_sections}")
        failed = True
    if missing_headers:
        failures.append(f"missing headers: {missing_headers}")
        print(f"[x] FAILED: missing headers: {missing_headers}")
        failed = True

    # --- M-03 check 1: Status value must be valid and non-empty ---
    status_value: str | None = None
    for candidate in VALID_STATUSES:
        if f"**Status:** {candidate}" in content:
            status_value = candidate
            break
    if status_value is None:
        failures.append("missing or invalid Status header")
        print("[x] FAILED: **Status:** header is missing, empty, or has an invalid value.")
        print(f"   Must be one of: {' | '.join(VALID_STATUSES)}")
        failed = True

    # --- M-03 check 2: Context Pointers section must contain at least one bullet ---
    context_body = _extract_section_body(content, "## Context Pointers")
    if context_body and not _BULLET_LINE_RE.search(context_body):
        failures.append("Context Pointers contains no pointer lines")
        print("[x] FAILED: ## Context Pointers section exists but contains no pointer lines.")
        print("   Add at least one '- <file or path>' entry.")
        failed = True

    # --- M-03 check 3: Active Task must have a non-empty Description line ---
    task_body = _extract_section_body(content, "## Active Task")
    if task_body:
        desc_match = _DESCRIPTION_RE.search(task_body)
        if desc_match is None:
            failures.append("Active Task has no Description line")
            print("[x] FAILED: ## Active Task section has no **Description:** line.")
            print("   Add: **Description:** <what the task is>")
            failed = True
        elif not desc_match.group(1).strip():
            failures.append("Active Task Description is empty")
            print("[x] FAILED: **Description:** in ## Active Task is empty.")
            print("   Provide a non-empty task description.")
            failed = True

    if args.continuation is not None:
        continuation_failures = _validate_continuation(args.continuation, args.repo_root or Path.cwd())
        if continuation_failures:
            failures.extend(continuation_failures)
            for failure in continuation_failures:
                print(f"[x] FAILED: {failure}")
            failed = True

    result = build_verification_result(path, failures)
    _write_result_or_exit(args.json_output, result)

    if failed:
        sys.exit(1)

    if status_value in ("active", "paused"):
        warning = _stale_branch_warning(content, args.repo_root or Path.cwd())
        if warning is not None:
            print(f"[!] WARNING: possibly stale: {warning}")
    print(f"[+] PASSED: All required sections and headers present (status: {status_value}).")
    sys.exit(0)


if __name__ == "__main__":
    main()
