import subprocess
import sys
from pathlib import Path

import pytest


SCRIPT = Path(__file__).resolve().parents[1] / "skills" / "architect" / "scripts" / "verify_spec.py"


@pytest.mark.parametrize(
    "criteria",
    [
        "<!-- AC-001: TODO -->",
        "| AC-001 | [precondition] | [action] | [observable outcome] | unit | [fixture] |",
    ],
)
def test_spec_gate_rejects_placeholder_acceptance_criteria(tmp_path: Path, criteria: str) -> None:
    (tmp_path / "SPEC.md").write_text(
        "---\nspec_schema_version: 1\n---\n# Specification\n"
        + ("Some specification content.\n" * 40)
        + f"\n## Acceptance Criteria\n{criteria}\n",
        encoding="utf-8",
    )

    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--specs-dir", str(tmp_path)],
        capture_output=True,
        text=True,
    )

    assert result.returncode == 1
    assert "acceptance-missing" in result.stdout


def test_spec_gate_accepts_completed_acceptance_table(tmp_path: Path) -> None:
    (tmp_path / "SPEC.md").write_text(
        "---\nspec_schema_version: 1\n---\n# Specification\n"
        + ("Some specification content.\n" * 40)
        + "\n## Acceptance Criteria\n"
        + "| AC-001 | A cart totals $100 | Checkout in Ontario | Total is $113 | unit | 13% tax calculation |\n",
        encoding="utf-8",
    )

    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--specs-dir", str(tmp_path)],
        capture_output=True,
        text=True,
    )

    assert result.returncode == 0
    assert "PASSED" in result.stdout
