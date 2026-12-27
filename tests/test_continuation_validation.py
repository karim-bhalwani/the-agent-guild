import hashlib
import subprocess
import sys
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[1] / "skills" / "context-engineer" / "scripts" / "verify_session_state.py"

STATE = """\
---
session_state_schema_version: 2
status: active
agent: tester
---
# Session State
> **Last Updated:** 2026-01-01T00:00:00Z
> **Last Agent:** tester
> **Status:** active
## Pipeline Position
## Active Task
- **Description:** Testing continuation
## Completed Steps
## Pending Steps
## Blockers
## Errors, Blockers, and Attempted Fixes
## Open Questions
## Do Not Redo
## Context Pointers
- plan.md
## Context Cache
## Decisions Made This Session
## Notes for Next Session
## Pipeline Loop
"""


def test_ac_p12_02_verified_claim_without_checks_is_rejected(tmp_path: Path) -> None:
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: verified\n"
        "review_required: 'no'\nreview_status: not_required\n"
        "commit_status: not_committed\nevidence: []\n```\n",
        encoding="utf-8",
    )

    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )

    assert result.returncode == 1
    assert "observed passing check" in (result.stdout + result.stderr)


def test_ac_p12_02_rejects_artifact_path_traversal(tmp_path: Path) -> None:
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: verified\n"
        "review_required: 'no'\nreview_status: not_required\ncommit_status: not_committed\n"
        "evidence:\n  - kind: check\n    claim: passed\n    status: observed\n"
        "    command: test-command\n    exit_code: 0\n    evidence_ref: ../outside.txt\n```\n",
        encoding="utf-8",
    )

    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )

    assert result.returncode == 1
    assert "unsafe artifact path" in (result.stdout + result.stderr)


def test_ac_p12_02_verified_claim_requires_review_evidence(tmp_path: Path) -> None:
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    (tmp_path / "check.txt").write_text("passed", encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: verified\n"
        "review_required: 'yes'\nreview_status: pass\ncommit_status: not_committed\n"
        "evidence:\n  - kind: check\n    claim: passed\n    status: observed\n"
        "    command: test-command\n    exit_code: 0\n    evidence_ref: check.txt\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "independent review evidence" in (result.stdout + result.stderr)


def test_ac_p12_03_branch_mismatch_requires_revalidation(tmp_path: Path) -> None:
    subprocess.run(["git", "init", "-b", "fixture", str(tmp_path)], capture_output=True, check=True, timeout=30)
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    (tmp_path / "check.txt").write_text("passed", encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: verified\nbranch: other-branch\n"
        "review_required: 'no'\nreview_status: not_required\ncommit_status: not_committed\n"
        "evidence:\n  - kind: check\n    claim: passed\n    status: observed\n"
        "    command: test-command\n    exit_code: 0\n    evidence_ref: check.txt\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "branch mismatch" in (result.stdout + result.stderr)


def test_ac_p12_03_changed_reviewed_file_requires_revalidation(tmp_path: Path) -> None:
    subprocess.run(["git", "init", "-b", "fixture", str(tmp_path)], capture_output=True, check=True, timeout=30)
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    (tmp_path / "check.txt").write_text("passed", encoding="utf-8")
    (tmp_path / "reviewed.txt").write_text("changed", encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: verified\nbranch: fixture\n"
        "review_required: 'no'\nreview_status: not_required\ncommit_status: not_committed\n"
        "scope:\n  - path: reviewed.txt\n    sha256: '" + "0" * 64 + "'\n"
        "evidence:\n  - kind: check\n    claim: passed\n    status: observed\n"
        "    command: test-command\n    exit_code: 0\n    evidence_ref: check.txt\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "scope file changed" in (result.stdout + result.stderr)


def test_ac_p12_03_committed_work_requires_commit_proof(tmp_path: Path) -> None:
    subprocess.run(["git", "init", "-b", "fixture", str(tmp_path)], capture_output=True, check=True, timeout=30)
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    (tmp_path / "check.txt").write_text("passed", encoding="utf-8")
    (tmp_path / "reviewed.txt").write_text("current", encoding="utf-8")
    digest = hashlib.sha256(b"current").hexdigest()
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: committed\nbranch: fixture\n"
        "review_required: 'no'\nreview_status: not_required\ncommit_status: committed\n"
        f"scope:\n  - path: reviewed.txt\n    sha256: '{digest}'\n"
        "evidence:\n  - kind: check\n    claim: passed\n    status: observed\n"
        "    command: test-command\n    exit_code: 0\n    evidence_ref: check.txt\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "commit hash" in (result.stdout + result.stderr)


def test_ac_p12_02_unclosed_evidence_block_is_not_legacy(tmp_path: Path) -> None:
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text("```yaml continuation-evidence\nwork_status: verified\n", encoding="utf-8")
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "malformed continuation evidence" in (result.stdout + result.stderr)


def test_ac_p12_03_changed_evidence_requires_revalidation(tmp_path: Path) -> None:
    subprocess.run(["git", "init", "-b", "fixture", str(tmp_path)], capture_output=True, check=True, timeout=30)
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    (tmp_path / "check.txt").write_text("changed", encoding="utf-8")
    (tmp_path / "reviewed.txt").write_text("current", encoding="utf-8")
    digest = hashlib.sha256(b"current").hexdigest()
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: verified\nbranch: fixture\n"
        "review_required: 'no'\nreview_status: not_required\ncommit_status: not_committed\n"
        f"scope:\n  - path: reviewed.txt\n    sha256: '{digest}'\n"
        "evidence:\n  - kind: check\n    claim: passed\n    status: observed\n"
        "    command: test-command\n    exit_code: 0\n    evidence_ref: check.txt\n"
        f"    sha256: '{'0' * 64}'\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "evidence artifact changed" in (result.stdout + result.stderr)


def test_ac_p12_03_unobservable_head_requires_revalidation(tmp_path: Path) -> None:
    subprocess.run(["git", "init", "-b", "fixture", str(tmp_path)], capture_output=True, check=True, timeout=30)
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    (tmp_path / "check.txt").write_text("passed", encoding="utf-8")
    (tmp_path / "reviewed.txt").write_text("current", encoding="utf-8")
    digest = hashlib.sha256(b"current").hexdigest()
    check_digest = hashlib.sha256(b"passed").hexdigest()
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: verified\nbranch: fixture\n"
        f"head: '{'0' * 40}'\n"
        "review_required: 'no'\nreview_status: not_required\ncommit_status: not_committed\n"
        f"scope:\n  - path: reviewed.txt\n    sha256: '{digest}'\n"
        "evidence:\n  - kind: check\n    claim: passed\n    status: observed\n"
        f"    command: test-command\n    exit_code: 0\n    evidence_ref: check.txt\n    sha256: '{check_digest}'\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "HEAD" in (result.stdout + result.stderr)


def test_ac_p12_04_repeated_resume_is_read_only(tmp_path: Path) -> None:
    source = SCRIPT.parents[3]
    repo = tmp_path / "repo"
    subprocess.run(
        ["git", "clone", "--quiet", "--no-checkout", "--no-hardlinks", str(source), str(repo)],
        capture_output=True,
        check=True,
        timeout=30,
    )
    subprocess.run(
        ["git", "-C", str(repo), "switch", "-c", "continuation-fixture"],
        capture_output=True,
        check=True,
        timeout=30,
    )
    head = subprocess.run(
        ["git", "-C", str(repo), "rev-parse", "HEAD"], capture_output=True, text=True, check=True, timeout=30
    ).stdout.strip()
    branch = subprocess.run(
        ["git", "-C", str(repo), "branch", "--show-current"],
        capture_output=True,
        text=True,
        check=True,
        timeout=30,
    ).stdout.strip()
    state_dir = repo / "state"
    state_dir.mkdir()
    state = state_dir / "SESSION_STATE.md"
    state.write_text(STATE, encoding="utf-8")
    (repo / "check.txt").write_bytes(b"passed")
    (repo / "review.txt").write_bytes(b"PASS")
    (repo / "reviewed.txt").write_bytes(b"current")
    check_hash = hashlib.sha256(b"passed").hexdigest()
    review_hash = hashlib.sha256(b"PASS").hexdigest()
    scope_hash = hashlib.sha256(b"current").hexdigest()
    handoff = repo / "handoff.md"
    handoff.write_text(
        f"```yaml continuation-evidence\nwork_status: verified\nbranch: {branch}\nhead: '{head}'\n"
        "review_required: 'yes'\nreview_status: pass\ncommit_status: not_committed\n"
        "implementation_actor: implementer-1\n"
        f"scope:\n  - path: reviewed.txt\n    sha256: '{scope_hash}'\n"
        "evidence:\n  - kind: check\n    claim: passed\n    status: observed\n"
        f"    command: test-command\n    exit_code: 0\n    evidence_ref: check.txt\n    sha256: '{check_hash}'\n"
        "  - kind: review\n    claim: reviewed\n    status: independently_reviewed\n"
        f"    actor_role: guardian\n    actor_id: reviewer-1\n    evidence_ref: review.txt\n    sha256: '{review_hash}'\n```\n",
        encoding="utf-8",
    )
    command = [
        sys.executable,
        str(SCRIPT),
        "--state-dir",
        str(state_dir),
        "--continuation",
        str(handoff),
        "--repo-root",
        str(repo),
    ]
    before = (state.read_bytes(), handoff.read_bytes())
    first = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", check=False, timeout=30)
    second = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", check=False, timeout=30)
    assert first.returncode == second.returncode == 0
    assert "evidence consistent" in first.stdout.lower()
    assert first.stdout == second.stdout
    assert (state.read_bytes(), handoff.read_bytes()) == before


@pytest.mark.parametrize(
    "block",
    [
        "work_status: verified\nwork_status: implemented_unverified\n",
        "work_status: bogus\n",
        "work_status: []\n",
        "work_status: implemented_unverified\nevidence: [\n",
        "work_status: implemented_unverified\nevidence:\n  - status: invented\n    claim: x\n",
    ],
)
def test_ac_p12_02_rejects_malformed_or_ambiguous_evidence(tmp_path: Path, block: str) -> None:
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text(f"```yaml continuation-evidence\n{block}```\n", encoding="utf-8")
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1


@pytest.mark.parametrize(
    ("check", "expected"),
    [
        ("status: reported\n    command: test\n    exit_code: 0", "observed passing check"),
        ("status: observed\n    command: test\n    exit_code: false", "observed passing check"),
        (
            "status: observed\n    command: test\n    exit_code: 0\n    evidence_ref: missing.txt",
            "missing or invalid artifact",
        ),
    ],
)
def test_ac_p12_02_rejects_unproven_check_results(tmp_path: Path, check: str, expected: str) -> None:
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: verified\n"
        "review_required: 'no'\nreview_status: not_required\ncommit_status: not_committed\n"
        f"evidence:\n  - kind: check\n    claim: passed\n    {check}\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert expected in (result.stdout + result.stderr)


def test_ac_p12_01_legacy_handoff_stays_unverified(tmp_path: Path) -> None:
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text("Goal: Legacy handoff\nNext action: Inspect evidence\n", encoding="utf-8")
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 0
    assert "evidence unverified" in result.stdout.lower()


def test_ac_p12_02_untrusted_handoff_outside_root_is_rejected(tmp_path: Path) -> None:
    repo = tmp_path / "repo"
    repo.mkdir()
    state_dir = repo / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    handoff = tmp_path / "outside.md"
    handoff.write_text("Goal: Not inside repository\n", encoding="utf-8")
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(repo),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "unsafe continuation path" in (result.stdout + result.stderr)


def test_ac_p12_02_rejects_invalid_commit_status(tmp_path: Path) -> None:
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: implemented_unverified\ncommit_status: imaginary\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "commit status" in (result.stdout + result.stderr)


def test_ac_p12_02_unverified_work_cannot_claim_review_without_proof(tmp_path: Path) -> None:
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: implemented_unverified\n"
        "review_required: 'yes'\nreview_status: pass\ncommit_status: not_committed\nevidence: []\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "independent review evidence" in (result.stdout + result.stderr)


def test_ac_p12_03_existing_commit_is_checked_without_creating_a_commit(tmp_path: Path) -> None:
    source = SCRIPT.parents[3]
    repo = tmp_path / "repo"
    subprocess.run(
        ["git", "clone", "--quiet", "--no-checkout", "--no-hardlinks", str(source), str(repo)],
        capture_output=True,
        check=True,
        timeout=30,
    )
    subprocess.run(
        ["git", "-C", str(repo), "switch", "-c", "continuation-fixture"],
        capture_output=True,
        check=True,
        timeout=30,
    )
    head = subprocess.run(
        ["git", "-C", str(repo), "rev-parse", "HEAD"], capture_output=True, text=True, check=True, timeout=30
    ).stdout.strip()
    branch = subprocess.run(
        ["git", "-C", str(repo), "branch", "--show-current"], capture_output=True, text=True, check=True, timeout=30
    ).stdout.strip()
    changed = subprocess.run(
        [
            "git",
            "-C",
            str(repo),
            "diff-tree",
            "--root",
            "--no-commit-id",
            "--name-only",
            "--diff-filter=AM",
            "-r",
            head,
        ],
        capture_output=True,
        text=True,
        check=True,
        timeout=30,
    ).stdout.splitlines()
    assert changed
    ref = changed[0]
    original = subprocess.run(
        ["git", "-C", str(repo), "show", f"{head}:{ref}"], capture_output=True, check=True, timeout=30
    ).stdout
    tracked = repo / ref
    tracked.parent.mkdir(parents=True, exist_ok=True)
    tracked.write_bytes(original)
    (repo / "check.txt").write_bytes(b"passed")
    state_dir = repo / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    handoff = repo / "handoff.md"
    scope_hash = hashlib.sha256(original).hexdigest()
    check_hash = hashlib.sha256(b"passed").hexdigest()
    handoff.write_text(
        f"```yaml continuation-evidence\nwork_status: committed\nbranch: {branch}\nhead: '{head}'\n"
        f"review_required: 'no'\nreview_status: not_required\ncommit_status: committed\ncommit_hash: '{head}'\n"
        f"scope:\n  - path: {ref}\n    sha256: '{scope_hash}'\n"
        "evidence:\n  - kind: check\n    claim: passed\n    status: observed\n"
        f"    command: test-command\n    exit_code: 0\n    evidence_ref: check.txt\n    sha256: '{check_hash}'\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(repo),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 0, result.stdout + result.stderr
    assert "evidence consistent" in result.stdout.lower()


def test_ac_p12_02_review_pass_requires_distinct_named_reviewer(tmp_path: Path) -> None:
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    (tmp_path / "review.txt").write_text("PASS", encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: implemented_unverified\n"
        "review_required: 'yes'\nreview_status: pass\ncommit_status: not_committed\n"
        "evidence:\n  - kind: review\n    claim: passed\n    status: independently_reviewed\n"
        "    actor_role: guardian\n    evidence_ref: review.txt\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "distinct reviewer identity" in (result.stdout + result.stderr)


def test_ac_p12_02_malformed_checkpoint_yaml_is_rejected(tmp_path: Path) -> None:
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    malformed = STATE.replace("status: active\n", "status: [active\n", 1)
    (state_dir / "SESSION_STATE.md").write_text(malformed, encoding="utf-8")
    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--state-dir", str(state_dir)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "malformed YAML frontmatter" in (result.stdout + result.stderr)


def test_ac_p12_02_a_passing_check_does_not_hide_a_failed_check(tmp_path: Path) -> None:
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    (tmp_path / "check.txt").write_text("results", encoding="utf-8")
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: verified\n"
        "review_required: 'no'\nreview_status: not_required\ncommit_status: not_committed\n"
        "evidence:\n  - kind: check\n    claim: passed\n    status: observed\n"
        "    command: test-one\n    exit_code: 0\n    evidence_ref: check.txt\n"
        "  - kind: check\n    claim: failed\n    status: observed\n"
        "    command: test-two\n    exit_code: 1\n    evidence_ref: check.txt\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "failed check" in (result.stdout + result.stderr)


def test_ac_p12_03_nonexistent_commit_is_not_accepted(tmp_path: Path) -> None:
    subprocess.run(["git", "init", "-b", "fixture", str(tmp_path)], capture_output=True, check=True, timeout=30)
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    (state_dir / "SESSION_STATE.md").write_text(STATE, encoding="utf-8")
    (tmp_path / "check.txt").write_bytes(b"passed")
    (tmp_path / "reviewed.txt").write_bytes(b"current")
    scope_hash = hashlib.sha256(b"current").hexdigest()
    handoff = tmp_path / "handoff.md"
    handoff.write_text(
        "```yaml continuation-evidence\nwork_status: committed\nbranch: fixture\n"
        "review_required: 'no'\nreview_status: not_required\ncommit_status: committed\n"
        f"commit_hash: '{'0' * 40}'\nscope:\n  - path: reviewed.txt\n    sha256: '{scope_hash}'\n"
        "evidence:\n  - kind: check\n    claim: passed\n    status: observed\n"
        "    command: test-command\n    exit_code: 0\n    evidence_ref: check.txt\n```\n",
        encoding="utf-8",
    )
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--state-dir",
            str(state_dir),
            "--continuation",
            str(handoff),
            "--repo-root",
            str(tmp_path),
        ],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )
    assert result.returncode == 1
    assert "cannot verify commit hash" in (result.stdout + result.stderr)


@pytest.mark.parametrize(
    ("status", "branch", "warns"),
    [
        ("active", "feat/finished-work", True),
        ("paused", "feat/finished-work", True),
        ("completed", "feat/finished-work", False),
        ("active", "fixture", False),
    ],
)
def test_state_that_names_another_branch_is_flagged(tmp_path: Path, status: str, branch: str, warns: bool) -> None:
    subprocess.run(["git", "init", "-b", "fixture", str(tmp_path)], capture_output=True, check=True, timeout=30)
    state = STATE.replace("active", status).replace(
        "- **Description:** Testing continuation", f"- **Description:** Testing; **Branch:** `{branch}`"
    )
    (tmp_path / "SESSION_STATE.md").write_text(state, encoding="utf-8")

    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--state-dir", str(tmp_path), "--repo-root", str(tmp_path)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
        timeout=30,
    )

    assert result.returncode == 0, result.stdout + result.stderr
    assert ("possibly stale" in result.stdout) == warns
