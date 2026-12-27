"""Patches in evals/optimize/candidates must stay applicable and small enough for `compare.py --mode remove`."""

import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
CANDIDATES = sorted((ROOT / "evals/optimize/candidates").glob("*.patch"))


@pytest.mark.parametrize("patch", CANDIDATES, ids=lambda path: path.name)
def test_candidate_patch_applies_and_only_shrinks_one_guidance_file(patch: Path) -> None:
    subprocess.run(["git", "apply", "--check", str(patch)], cwd=ROOT, check=True, capture_output=True)
    lines = patch.read_text(encoding="utf-8").splitlines()
    targets = [line.removeprefix("+++ b/") for line in lines if line.startswith("+++ ")]
    added = [line[1:] for line in lines if line.startswith("+") and not line.startswith("+++") and line[1:].strip()]
    removed = [line[1:] for line in lines if line.startswith("-") and not line.startswith("---")]

    assert len(targets) == 1
    assert targets[0].startswith(("instructions/", "skills/", "agents/"))
    assert len(added) <= 5
    assert all(len(line) <= 200 for line in added)
    assert sum(map(len, added)) < sum(map(len, removed))
