"""Deterministic proofs for shared-workspace subagent dispatch safety."""

from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
VERIFIER = REPO_ROOT / "skills" / "subagent-execution" / "scripts" / "verify_dispatch.py"


def _write_dispatch(
    path: Path,
    task_id: str,
    workspace_mode: str,
    workspace: str,
    allowed_paths: str,
) -> None:
    """Write a valid dispatch fixture with the requested workspace ownership."""
    path.write_text(
        f"""## Task: {task_id}

**Task ID**: {task_id}
**Plan ID**: shared-workspace-proof
**Agent**: senior-developer
**Context Mode**: fresh
**Workspace Mode**: {workspace_mode}
**Workspace**: {workspace}
**Allowed Write Paths**: {allowed_paths}
**Forbidden Paths**: all other files
**Allowed Tools**: view, apply_patch
**Credentials**: none
**External Side Effects**: none
**Verification**: run the focused proof
**Expected Evidence**: command output and changed-file list

### Scope In

Edit only the authorized file paths.

### Scope Out

Do not edit other files.

### Acceptance Criteria

- [ ] The worker is confined to its authorized files.

### Output Contract

Return Task ID, Plan ID, status, workspace, changed files, verification, evidence, and concerns.
""",
        encoding="utf-8",
    )


def _run(
    *dispatches: Path,
    cwd: Path = REPO_ROOT,
    checkout_root: Path | None = None,
) -> subprocess.CompletedProcess[str]:
    """Run the actual dispatch verifier against one package or a package group."""
    command = [sys.executable, str(VERIFIER)]
    if checkout_root is not None:
        command.extend(["--checkout-root", str(checkout_root)])
    command.extend(str(path) for path in dispatches)
    return subprocess.run(
        command,
        check=False,
        capture_output=True,
        text=True,
        timeout=30,
        cwd=cwd,
    )


def main() -> int:
    """Run focused dispatch ownership proofs."""
    with tempfile.TemporaryDirectory(prefix="subagent-dispatch-proof-") as temp_dir:
        root = Path(temp_dir)
        first = root / "first.md"
        second = root / "second.md"
        overlap = root / "overlap.md"
        parent_overlap = root / "parent-overlap.md"
        glob = root / "glob.md"
        mismatch = root / "mismatch.md"
        unspecified = root / "unspecified.md"
        workspace_alias = root / "workspace-alias.md"
        workspace_alias_dot = root / "workspace-alias-dot.md"
        workspace_parent_segment = root / "workspace-parent-segment.md"
        existing_directory = root / "existing-directory.md"
        _write_dispatch(first, "writer-first", "shared-disjoint", "main worktree", "skills/alpha/SKILL.md")
        _write_dispatch(second, "writer-second", "shared-disjoint", "main worktree", "skills/beta/SKILL.md")
        _write_dispatch(overlap, "writer-overlap", "shared-disjoint", "main worktree", "skills/alpha/SKILL.md")
        _write_dispatch(parent_overlap, "writer-parent", "shared-disjoint", "main worktree", "skills/alpha")
        _write_dispatch(glob, "writer-glob", "shared-disjoint", "main worktree", "skills/alpha/**")
        _write_dispatch(mismatch, "writer-mismatch", "shared-disjoint", "other worktree", "skills/gamma/SKILL.md")
        _write_dispatch(unspecified, "writer-unspecified", "shared-disjoint", "n/a", "skills/delta/SKILL.md")
        _write_dispatch(workspace_alias, "writer-alias", "exclusive", "/tmp/worktree", "src/shared.py")
        _write_dispatch(workspace_alias_dot, "writer-alias-dot", "exclusive", "/tmp//worktree/./", "src/shared.py")
        _write_dispatch(
            workspace_parent_segment,
            "writer-parent-segment",
            "exclusive",
            "/tmp/intermediate/../worktree",
            "src/shared.py",
        )
        _write_dispatch(
            existing_directory,
            "writer-existing-directory",
            "shared-disjoint",
            "main worktree",
            "skills/subagent-execution",
        )

        single = _run(first)
        if single.returncode != 0:
            print(f"FAIL: valid shared-disjoint dispatch rejected: {single.stdout}{single.stderr}")
            return 1
        disjoint = _run(first, second)
        if disjoint.returncode != 0:
            print(f"FAIL: disjoint shared dispatches rejected: {disjoint.stdout}{disjoint.stderr}")
            return 1
        overlap_result = _run(first, overlap)
        if overlap_result.returncode != 1 or "DISPATCH_SHARED_WRITE_OVERLAP" not in overlap_result.stdout:
            print(f"FAIL: overlapping shared writes were not rejected: {overlap_result.stdout}")
            return 1
        parent_result = _run(first, parent_overlap)
        if parent_result.returncode != 1 or "DISPATCH_SHARED_WRITE_OVERLAP" not in parent_result.stdout:
            print(f"FAIL: parent-child shared writes were not rejected: {parent_result.stdout}")
            return 1
        mismatch_result = _run(first, mismatch)
        if mismatch_result.returncode != 1 or "DISPATCH_SHARED_WORKSPACE_MISMATCH" not in mismatch_result.stdout:
            print(f"FAIL: inconsistent shared workspace labels were not rejected: {mismatch_result.stdout}")
            return 1
        glob_result = _run(glob)
        if glob_result.returncode != 1 or "DISPATCH_SHARED_PATH_NOT_EXACT" not in glob_result.stdout:
            print(f"FAIL: wildcard shared path was not rejected: {glob_result.stdout}")
            return 1
        unspecified_result = _run(unspecified)
        if unspecified_result.returncode != 1 or "DISPATCH_SHARED_WORKSPACE_MISSING" not in unspecified_result.stdout:
            print(f"FAIL: unspecified shared workspace was not rejected: {unspecified_result.stdout}")
            return 1
        alias_result = _run(workspace_alias, workspace_alias_dot)
        if alias_result.returncode != 1 or "DISPATCH_WORKSPACE_REUSED" not in alias_result.stdout:
            print(f"FAIL: equivalent workspace paths were not rejected: {alias_result.stdout}")
            return 1
        parent_segment_result = _run(workspace_alias, workspace_parent_segment)
        if parent_segment_result.returncode != 1 or "DISPATCH_WORKSPACE_REUSED" not in parent_segment_result.stdout:
            print(f"FAIL: parent-segment workspace aliases were not rejected: {parent_segment_result.stdout}")
            return 1
        directory_result = _run(existing_directory, cwd=REPO_ROOT / "skills" / "subagent-execution")
        if directory_result.returncode != 1 or "DISPATCH_SHARED_PATH_IS_DIRECTORY" not in directory_result.stdout:
            print(f"FAIL: checkout root was not discovered from a subdirectory: {directory_result.stdout}")
            return 1
        explicit_root_result = _run(existing_directory, cwd=root, checkout_root=REPO_ROOT)
        if (
            explicit_root_result.returncode != 1
            or "DISPATCH_SHARED_PATH_IS_DIRECTORY" not in explicit_root_result.stdout
        ):
            print(f"FAIL: explicit checkout root was not used: {explicit_root_result.stdout}")
            return 1

    print("PASS: shared-workspace dispatch isolation")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
