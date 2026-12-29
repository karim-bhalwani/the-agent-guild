"""Deterministic proofs for impact review and subagent dispatch contracts."""

from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
VERIFIER = REPO_ROOT / "skills" / "subagent-execution" / "scripts" / "verify_dispatch.py"


def _run_verifier(dispatch: Path, result: Path | None = None) -> subprocess.CompletedProcess[str]:
    command = [sys.executable, str(VERIFIER), str(dispatch)]
    if result is not None:
        command.extend(("--result", str(result)))
    return subprocess.run(command, check=False, capture_output=True, text=True)


def _write_dispatch(
    path: Path,
    *,
    workspace_mode: str,
    allowed_write_paths: str,
    allowed_tools: str = "read, search, edit, execute",
) -> None:
    path.write_text(
        f"""\
## Task: Add correlated dispatch validation

**Task ID**: dispatch-contract
**Plan ID**: package-2026-10-11
**Agent**: senior-developer
**Context Mode**: fresh
**Workspace Mode**: {workspace_mode}
**Workspace**: C:\\worktrees\\dispatch-contract
**Allowed Write Paths**: {allowed_write_paths}
**Forbidden Paths**: secrets/**, hooks/**
**Allowed Tools**: {allowed_tools}
**Credentials**: none
**External Side Effects**: none
**Verification**: uv run python ci/impact_dispatch_proofs.py
**Expected Evidence**: command, exit code, and changed-file list

### Scope In

Implement the dispatch verifier.

### Scope Out

Do not modify hooks.

### Acceptance Criteria

- [ ] The verifier accepts this package.

### Output Contract

Return task ID, plan ID, status, workspace, changed files, verification, evidence, and concerns.
""",
        encoding="utf-8",
    )


def _prove_dispatch_contract() -> None:
    with tempfile.TemporaryDirectory(prefix="dispatch-contract-proof-") as temp_dir:
        root = Path(temp_dir)
        valid = root / "valid.md"
        _write_dispatch(
            valid,
            workspace_mode="exclusive",
            allowed_write_paths="skills/subagent-execution/**, ci/impact_dispatch_proofs.py",
        )
        completed = _run_verifier(valid)
        if completed.returncode != 0:
            raise AssertionError(f"valid exclusive dispatch package was rejected: {completed.stdout}")

        invalid_read_only = root / "invalid-read-only.md"
        _write_dispatch(
            invalid_read_only,
            workspace_mode="read-only",
            allowed_write_paths="skills/subagent-execution/**",
        )
        completed = _run_verifier(invalid_read_only)
        if "DISPATCH_READ_ONLY_WRITES_ALLOWED" not in completed.stdout:
            raise AssertionError("read-only dispatch package accepted write paths")

        invalid_shared = root / "invalid-shared.md"
        _write_dispatch(
            invalid_shared,
            workspace_mode="exclusive",
            allowed_write_paths="skills/subagent-execution/**",
        )
        invalid_shared.write_text(
            invalid_shared.read_text(encoding="utf-8").replace(
                "C:\\worktrees\\dispatch-contract",
                "current",
            ),
            encoding="utf-8",
        )
        completed = _run_verifier(invalid_shared)
        if "DISPATCH_EXCLUSIVE_WORKSPACE_INVALID" not in completed.stdout:
            raise AssertionError("exclusive dispatch package accepted a shared workspace")

        invalid_identity = root / "invalid-identity.md"
        _write_dispatch(
            invalid_identity,
            workspace_mode="exclusive",
            allowed_write_paths="skills/subagent-execution/**",
        )
        invalid_identity.write_text(
            invalid_identity.read_text(encoding="utf-8").replace(
                "dispatch-contract",
                "bad identity",
                1,
            ),
            encoding="utf-8",
        )
        completed = _run_verifier(invalid_identity)
        if "DISPATCH_IDENTITY_INVALID" not in completed.stdout:
            raise AssertionError("dispatch package accepted a malformed correlation identity")

        invalid_effect = root / "invalid-effect.md"
        _write_dispatch(
            invalid_effect,
            workspace_mode="exclusive",
            allowed_write_paths="skills/subagent-execution/**",
        )
        invalid_effect.write_text(
            invalid_effect.read_text(encoding="utf-8").replace(
                "**External Side Effects**: none",
                "**External Side Effects**: publish release",
            ),
            encoding="utf-8",
        )
        completed = _run_verifier(invalid_effect)
        if "DISPATCH_EXTERNAL_EFFECTS_FORBIDDEN" not in completed.stdout:
            raise AssertionError("dispatch package accepted worker-owned external side effects")

        invalid_tools = root / "invalid-tools.md"
        _write_dispatch(
            invalid_tools,
            workspace_mode="exclusive",
            allowed_write_paths="skills/subagent-execution/**",
            allowed_tools="read, *",
        )
        completed = _run_verifier(invalid_tools)
        if "DISPATCH_TOOLS_UNBOUNDED" not in completed.stdout:
            raise AssertionError("dispatch package accepted wildcard tools in an explicit list")

        mismatched_result = root / "mismatched-result.md"
        mismatched_result.write_text(
            """\
**Task ID**: another-task
**Plan ID**: package-2026-10-11
**Status**: DONE
**Workspace**: C:\\worktrees\\dispatch-contract
**Changed Files**: skills/subagent-execution/SKILL.md
**Verification**: skipped
**Evidence**: no command output
**Concerns**: none
""",
            encoding="utf-8",
        )
        completed = _run_verifier(valid, mismatched_result)
        output = completed.stdout
        if "DISPATCH_RESULT_CORRELATION_MISMATCH" not in output:
            raise AssertionError("verifier accepted a result for a different task")
        if "DISPATCH_RESULT_EVIDENCE_MISMATCH" not in output:
            raise AssertionError("verifier accepted mismatched verification evidence")

        unauthorized_result = root / "unauthorized-result.md"
        unauthorized_result.write_text(
            """\
**Task ID**: dispatch-contract
**Plan ID**: package-2026-10-11
**Status**: DONE
**Workspace**: C:\\worktrees\\dispatch-contract
**Changed Files**: hooks\\quality-gate.ps1
**Verification**: uv run python ci/impact_dispatch_proofs.py
**Evidence**: command exited 0
**Concerns**: none
""",
            encoding="utf-8",
        )
        completed = _run_verifier(valid, unauthorized_result)
        if "DISPATCH_RESULT_UNAUTHORIZED_WRITE" not in completed.stdout:
            raise AssertionError("verifier accepted a changed file outside the authorized paths")


def _prove_guardian_contract() -> None:
    skill = (REPO_ROOT / "skills" / "guardian" / "SKILL.md").read_text(encoding="utf-8")
    reference = (REPO_ROOT / "skills" / "guardian" / "references" / "impact-proof.md").read_text(encoding="utf-8")
    for required in ("Impact Proof", "Central Safety Invariant", "Proof Level", "Cleared Risks"):
        if required not in skill and required not in reference:
            raise AssertionError(f"Guardian impact-proof contract is missing {required!r}")
    # Guardian has no terminal, so it must hand an executable proof over instead of claiming one.
    if "execute" in (REPO_ROOT / "agents" / "guardian.agent.md").read_text(encoding="utf-8").split("---")[1]:
        raise AssertionError("Guardian now has a terminal; review the proof hand-over in impact-proof.md")
    for required in ("Without a terminal", "Requested proof"):
        if required not in reference:
            raise AssertionError(f"Guardian impact-proof contract is missing {required!r}")


def main() -> int:
    _prove_dispatch_contract()
    _prove_guardian_contract()
    print("PASS: impact review and dispatch contracts")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
