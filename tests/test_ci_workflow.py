"""The Windows jobs name their suites one by one, so a new test file could be left out without a failure."""

import subprocess
import sys
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).resolve().parents[1]


def test_every_pester_suite_runs_in_exactly_one_windows_job():
    workflow = yaml.safe_load((ROOT / ".github/workflows/audit.yml").read_text(encoding="utf-8"))
    jobs = workflow["jobs"]["installer"]["strategy"]["matrix"]["include"]
    paths = [
        ROOT / part.replace("\\", "/").removeprefix("./")
        for job in jobs
        for part in job["suites"].split(";")
        if part.strip()
    ]

    runs = [suite for path in paths for suite in (path.rglob("*.Tests.ps1") if path.is_dir() else [path])]
    suites = [
        path
        for folder in ("tests", "templates", "hooks", "skills", "observe")
        for path in (ROOT / folder).rglob("*.Tests.ps1")
    ]

    assert sorted(runs) == sorted(suites)


def test_a_pull_request_commit_runs_ci_once() -> None:
    workflow = yaml.safe_load((ROOT / ".github/workflows/audit.yml").read_text(encoding="utf-8"))

    # The pull request run tests the change merged with main, so a run on push would repeat it.
    assert "push" not in workflow["on"]
    # The weekly run on main and the release workflow, which calls this one, stay as a second look.
    assert {"pull_request", "schedule", "workflow_call", "workflow_dispatch"} <= set(workflow["on"])


def test_a_release_audits_its_dependencies() -> None:
    workflow = yaml.safe_load((ROOT / ".github/workflows/audit.yml").read_text(encoding="utf-8"))
    job = workflow["jobs"]["dependency-audit"]

    # A called workflow sees the event of its caller, and the release workflow starts on a tag push.
    assert "github.event_name == 'push'" in job["if"]
    scope = next(step for step in job["steps"] if step.get("id") == "scope")
    assert '"$EVENT" != pull_request' in scope["run"]


@pytest.mark.skipif(sys.platform == "win32", reason="the release job runs on Linux")
def test_a_release_is_built_only_from_a_commit_on_main(tmp_path: Path) -> None:
    workflow = yaml.safe_load((ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8"))
    jobs = workflow["jobs"]
    assert jobs["ci"]["needs"] == "on-main"
    checkout, check = jobs["on-main"]["steps"]
    assert checkout["with"]["fetch-depth"] == 0

    def git(*arguments: str) -> None:
        identity = ["-c", "user.name=Example", "-c", "user.email=user@example.com"]
        subprocess.run(["git", *identity, *arguments], cwd=tmp_path, check=True, capture_output=True)

    def run_check() -> int:
        return subprocess.run(["bash", "-c", check["run"]], cwd=tmp_path, capture_output=True, check=False).returncode

    git("init", "-b", "main")
    git("commit", "--allow-empty", "-m", "first")
    git("commit", "--allow-empty", "-m", "second")
    git("update-ref", "refs/remotes/origin/main", "HEAD")
    assert run_check() == 0
    git("checkout", "--detach", "HEAD~1")
    assert run_check() == 0
    git("commit", "--allow-empty", "-m", "not reviewed")
    assert run_check() != 0


def test_dependabot_leaves_the_pinned_build_backend_alone() -> None:
    package = (ROOT / "mcp/tag-data-privacy/pyproject.toml").read_text(encoding="utf-8")
    assert 'requires = ["uv_build==' in package
    updates = yaml.safe_load((ROOT / ".github/dependabot.yml").read_text(encoding="utf-8"))["updates"]
    uv = next(update for update in updates if update["package-ecosystem"] == "uv")
    assert {"dependency-name": "uv-build"} in uv["ignore"]
