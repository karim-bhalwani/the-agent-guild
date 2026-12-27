import subprocess
import sys
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[1] / "skills" / "subagent-execution" / "scripts" / "verify_dispatch.py"


def _dispatch(
    path: Path, task: str, allowed: str, forbidden: str = "all other files", mode: str = "shared-disjoint"
) -> None:
    path.write_text(
        f"""**Task ID**: {task}
**Plan ID**: plan-001
**Agent**: worker
**Context Mode**: fresh
**Workspace Mode**: {mode}
**Workspace**: workspace-1
**Allowed Write Paths**: {allowed}
**Forbidden Paths**: {forbidden}
**Allowed Tools**: read, edit
**Credentials**: none
**External Side Effects**: none
**Verification**: run tests
**Expected Evidence**: test output

### Scope In
Authorized files.
### Scope Out
Other files.
### Acceptance Criteria
Authorized changes only.
### Output Contract
Task ID, Plan ID, status, workspace, changed files, verification, evidence, concerns.
""",
        encoding="utf-8",
    )


def _result(path: Path, changed: str) -> None:
    path.write_text(
        f"""**Task ID**: task-001
**Plan ID**: plan-001
**Status**: DONE
**Workspace**: workspace-1
**Changed Files**: {changed}
**Verification**: run tests
**Evidence**: tests passed
**Concerns**: none
""",
        encoding="utf-8",
    )


def _run(root: Path, dispatch: Path, result: Path | None = None) -> subprocess.CompletedProcess[str]:
    command = [sys.executable, str(SCRIPT), "--checkout-root", str(root), str(dispatch)]
    if result is not None:
        command.extend(["--result", str(result)])
    return subprocess.run(command, capture_output=True, text=True, encoding="utf-8", check=False)


@pytest.mark.parametrize("changed", ["src/../../outside.py", "src\\..\\outside.py", "C:\\outside.py"])
def test_changed_paths_reject_traversal_and_absolute_paths(tmp_path: Path, changed: str) -> None:
    dispatch = tmp_path / "dispatch.md"
    result = tmp_path / "result.md"
    _dispatch(dispatch, "task-001", "src/**", mode="exclusive")
    _result(result, changed)

    outcome = _run(tmp_path, dispatch, result)

    assert outcome.returncode == 1
    assert "DISPATCH_RESULT_UNAUTHORIZED_WRITE" in outcome.stdout


def test_forbidden_paths_override_allowed_paths(tmp_path: Path) -> None:
    dispatch = tmp_path / "dispatch.md"
    result = tmp_path / "result.md"
    _dispatch(dispatch, "task-001", "src/**", "src/auth/**", mode="exclusive")
    _result(result, "src/auth/login.py")

    outcome = _run(tmp_path, dispatch, result)

    assert outcome.returncode == 1
    assert "DISPATCH_RESULT_UNAUTHORIZED_WRITE" in outcome.stdout


def test_authorized_file_outside_forbidden_directory_is_accepted(tmp_path: Path) -> None:
    dispatch = tmp_path / "dispatch.md"
    result = tmp_path / "result.md"
    _dispatch(dispatch, "task-001", "src/**", "src/auth", mode="exclusive")
    _result(result, "src/account.py")

    outcome = _run(tmp_path, dispatch, result)

    assert outcome.returncode == 0, outcome.stdout + outcome.stderr


def test_forbidden_directory_also_blocks_descendants(tmp_path: Path) -> None:
    dispatch = tmp_path / "dispatch.md"
    result = tmp_path / "result.md"
    _dispatch(dispatch, "task-001", "src/**", "src/auth", mode="exclusive")
    _result(result, "src/auth/login.py")

    outcome = _run(tmp_path, dispatch, result)

    assert outcome.returncode == 1
    assert "DISPATCH_RESULT_UNAUTHORIZED_WRITE" in outcome.stdout


def test_shared_paths_reject_linked_target(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    import importlib.util

    spec = importlib.util.spec_from_file_location("dispatch_security_test", SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    monkeypatch.setitem(sys.modules, spec.name, module)
    spec.loader.exec_module(module)
    dispatch = tmp_path / "dispatch.md"
    _dispatch(dispatch, "task-001", "src/link.py")
    linked_path = tmp_path / "src" / "link.py"
    original_is_symlink = Path.is_symlink
    monkeypatch.setattr(Path, "is_symlink", lambda path: path == linked_path or original_is_symlink(path))

    findings = module.verify_dispatch(dispatch, tmp_path)

    assert any(finding.code == "DISPATCH_SHARED_PATH_LINKED" for finding in findings)


def test_shared_workers_cannot_write_hardlinks_to_same_file(tmp_path: Path) -> None:
    source = tmp_path / "source.py"
    alias = tmp_path / "alias.py"
    source.write_text("source\n", encoding="utf-8")
    alias.hardlink_to(source)
    first = tmp_path / "first.md"
    second = tmp_path / "second.md"
    _dispatch(first, "task-001", "source.py")
    _dispatch(second, "task-002", "alias.py")

    outcome = subprocess.run(
        [sys.executable, str(SCRIPT), "--checkout-root", str(tmp_path), str(first), str(second)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
    )

    assert outcome.returncode == 1
    assert "DISPATCH_SHARED_PATH_LINKED" in outcome.stdout
