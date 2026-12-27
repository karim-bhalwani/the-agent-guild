"""Tests for the release builder, the release workflow, and the private-path check."""

import hashlib
import subprocess
import zipfile
from pathlib import Path

import pytest
import yaml

from ci import build_release, verify_private_paths

ROOT = Path(__file__).resolve().parents[1]


def _git(root: Path, *arguments: str) -> None:
    identity = ["-c", "user.name=t", "-c", "user.email=t@example.test", "-c", "commit.gpgsign=false"]
    subprocess.run(["git", *identity, *arguments], cwd=root, check=True, capture_output=True)


@pytest.fixture
def repository(tmp_path: Path) -> Path:
    root = tmp_path / "repo"
    files = {
        "agents/a.agent.md": "agent\n",
        "hooks/x/é.ps1": "'x'\n",
        "docs/guide.md": "guide\n",
        "install.ps1": "'install'\n",
        "verify-installed-core.ps1": "'verify'\n",
        ".the-agent-guild-version": "version=2.0\nupdated=28-December-2026\n",
    }
    for name, text in files.items():
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(text.encode())
    _git(root, "init", "--quiet")
    _git(root, "add", "-A")
    _git(root, "commit", "--quiet", "-m", "init")
    _git(root, "tag", "v2.0")
    return root


def test_release_archive_lists_every_installed_file(repository: Path, tmp_path: Path) -> None:
    path = build_release.build(repository, "v2.0", tmp_path / "out")
    assert path.name == "the-agent-guild-2.0.zip"
    with zipfile.ZipFile(path) as archive:
        content = {name.removeprefix("the-agent-guild-2.0/"): archive.read(name) for name in archive.namelist()}
    lines = content["release-files.sha256"].decode("utf-8").splitlines()
    listed = {name: digest for digest, name in (line.split("  ", 1) for line in lines)}
    assert set(listed) == {
        "agents/a.agent.md",
        "hooks/x/é.ps1",
        "install.ps1",
        "verify-installed-core.ps1",
        ".the-agent-guild-version",
    }
    assert all(hashlib.sha256(content[name]).hexdigest() == digest for name, digest in listed.items())
    assert "docs/guide.md" in content
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    assert (tmp_path / "out" / "SHA256SUMS").read_text(encoding="utf-8") == f"{digest}  {path.name}\n"


def test_release_is_reproducible_and_ignores_uncommitted_changes(repository: Path, tmp_path: Path) -> None:
    first = build_release.build(repository, "v2.0", tmp_path / "one").read_bytes()
    (repository / "agents" / "a.agent.md").write_text("changed", encoding="utf-8")
    (repository / "agents" / "new.agent.md").write_text("new", encoding="utf-8")
    assert build_release.build(repository, "v2.0", tmp_path / "two").read_bytes() == first


def test_release_rejects_a_tag_that_does_not_match_the_marker(repository: Path, tmp_path: Path) -> None:
    _git(repository, "tag", "v2.1")
    with pytest.raises(build_release.ReleaseError, match="does not match version 2.0"):
        build_release.build(repository, "v2.1", tmp_path / "out")
    with pytest.raises(build_release.ReleaseError):
        build_release.build(repository, "v9.9", tmp_path / "out")


def test_release_workflow_runs_ci_first_and_only_drafts() -> None:
    workflow = yaml.safe_load((ROOT / ".github" / "workflows" / "release.yml").read_text(encoding="utf-8"))
    ci = yaml.safe_load((ROOT / ".github" / "workflows" / "audit.yml").read_text(encoding="utf-8"))
    assert workflow["on"] == {"push": {"tags": ["v*"]}}
    assert workflow["permissions"] == {"contents": "read"}
    assert workflow["jobs"]["ci"]["uses"] == "./.github/workflows/audit.yml"
    assert "workflow_call" in ci["on"]
    release = workflow["jobs"]["release"]
    assert release["needs"] == "ci"
    commands = "\n".join(step.get("run", "") for step in release["steps"])
    assert "gh release create" in commands
    assert "--draft" in commands
    attest = [step for step in release["steps"] if step.get("uses", "").startswith("actions/attest@")]
    assert attest[0]["if"] == "github.event.repository.visibility == 'public'"


# The account name is filled in at run time, so this file passes the check it tests.
@pytest.mark.parametrize(
    "text", [r"C:\Users\{0}\x", r"C:\\Users\\{0}\\x", "D:/Users/{0}/x", "/home/{0}/x", "/Users/{0}/x", "see /home/{0}."]
)
def test_private_path_is_found(text: str) -> None:
    assert verify_private_paths.private_paths("first line\n" + text.format("jdoe")) == [(2, "jdoe")]


@pytest.mark.parametrize(
    "text",
    [
        r"C:\Users\example\x",
        r"C:\Users\<name>\x",
        r"%USERPROFILE%\.copilot",
        "GET /users/data",
        "https://x.test/home/a",
        "/home/user/x",
    ],
)
def test_placeholder_path_is_accepted(text: str) -> None:
    assert verify_private_paths.private_paths(text) == []


def test_repository_has_no_private_paths() -> None:
    assert verify_private_paths.find_findings(ROOT) == []


def test_finding_does_not_repeat_the_name(repository: Path) -> None:
    (repository / "docs" / "guide.md").write_text(r"C:\Users\{0}\x".format("jdoe"), encoding="utf-8")
    findings = verify_private_paths.find_findings(repository)
    assert len(findings) == 1
    assert "docs/guide.md:1" in findings[0]
    assert "jdoe" not in findings[0]
