"""The flag pair that disables a skill must fail strict authoring checks."""

from __future__ import annotations

from pathlib import Path

import pytest

from ci.verify_skill_authoring import Mode, validate_skills

SKILL = """---
name: shared-standard
description: "Shared standard. USE FOR: tests. DO NOT USE FOR: anything else."
{flags}
---

# Shared standard

## Verification

Run the check.

## Constraints

None.
"""
DISABLED = "SKILL_AUTHORING_DISABLED_SKILL"


@pytest.mark.parametrize(
    ("flags", "mode", "severity"),
    [
        ("user-invocable: false\ndisable-model-invocation: true", "strict", "failure"),
        ("user-invocable: false\ndisable-model-invocation: true", "compatibility", "warning"),
        ("user-invocable: false", "strict", None),
        ("disable-model-invocation: true", "strict", None),
    ],
)
def test_only_the_disabling_flag_pair_is_reported(tmp_path: Path, flags: str, mode: Mode, severity: str | None) -> None:
    skill = tmp_path / "shared-standard" / "SKILL.md"
    skill.parent.mkdir()
    skill.write_text(SKILL.format(flags=flags), encoding="utf-8")

    _, findings = validate_skills(tmp_path, mode)

    assert [f.severity for f in findings if f.code == DISABLED] == ([severity] if severity else [])
    assert [f.code for f in findings if f.code != DISABLED] == []
