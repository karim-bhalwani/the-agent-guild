"""Deterministic standalone proofs for skill routing evaluation."""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
VERIFIER = REPO_ROOT / "ci" / "verify_skill_routing.py"


def _write_skill(skills_dir: Path, name: str, description: str) -> None:
    skill_dir = skills_dir / name
    skill_dir.mkdir(parents=True)
    (skill_dir / "SKILL.md").write_text(
        f'---\nname: {name}\ndescription: "{description}"\n---\n\n# {name}\n',
        encoding="utf-8",
    )


def _write_cases(path: Path, negative_prompt: str) -> None:
    payload = {
        "defaults": {
            "collision_error": 0.95,
            "collision_warning": 0.8,
            "minimum_case_coverage_percent": 50,
            "minimum_rank1_percent": 100,
            "top_k": 1,
        },
        "schema_version": 1,
        "skills": [
            {
                "negative_prompts": [
                    {
                        "owner": "debugging",
                        "prompt": negative_prompt,
                    },
                    {
                        "owner": "debugging",
                        "prompt": "investigate an unexpected runtime failure",
                    },
                ],
                "positive_prompts": [
                    "plan an API contract and define module boundaries",
                    "design the data model and public interfaces",
                    "write an architecture specification",
                ],
                "skill_name": "architect",
            }
        ],
    }
    path.write_text(f"{json.dumps(payload, indent=2)}\n", encoding="utf-8")


def _run(skills_dir: Path, cases_path: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [
            sys.executable,
            str(VERIFIER),
            "--skills-dir",
            str(skills_dir),
            "--cases",
            str(cases_path),
        ],
        check=False,
        capture_output=True,
        text=True,
        timeout=30,
    )


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="skill-routing-proof-") as temp_dir:
        root = Path(temp_dir)
        skills_dir = root / "skills"
        skills_dir.mkdir()
        _write_skill(
            skills_dir,
            "architect",
            "Authors architecture specifications, API contracts, data models, and module boundaries.",
        )
        _write_skill(
            skills_dir,
            "debugging",
            "Finds root causes for runtime failures, stack traces, and unexpected behavior.",
        )
        cases_path = root / "cases.json"
        _write_cases(cases_path, "trace a runtime failure to its root cause")
        passing = _run(skills_dir, cases_path)
        if passing.returncode != 0:
            sys.stderr.write(passing.stdout)
            sys.stderr.write(passing.stderr)
            return 1

        _write_cases(cases_path, "write an architecture specification")
        failing = _run(skills_dir, cases_path)
        if failing.returncode != 1 or "SKILL_ROUTING_NEGATIVE_RANK1" not in failing.stdout:
            sys.stderr.write(failing.stdout)
            sys.stderr.write(failing.stderr)
            return 1

    print("PASS: skill routing evaluator")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
