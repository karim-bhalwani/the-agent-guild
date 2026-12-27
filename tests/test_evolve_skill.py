"""Contract checks for the user-started /evolve skill (AC-FIX criteria in the Evolve plan)."""

from __future__ import annotations

from pathlib import Path

import yaml

ROOT = Path(__file__).parents[1]
SKILL = ROOT / "skills" / "evolve"


def _frontmatter(path: Path) -> dict[str, object]:
    _, header, _ = path.read_text(encoding="utf-8").split("---\n", 2)
    data = yaml.safe_load(header)
    assert isinstance(data, dict)
    return data


def test_ac_fix_1_only_the_user_can_start_the_skill() -> None:
    metadata = _frontmatter(SKILL / "SKILL.md")
    assert metadata["disable-model-invocation"] is True
    assert metadata.get("user-invocable", True) is True
    for agent in (ROOT / "agents").glob("*.agent.md"):
        assert "evolve" not in str(_frontmatter(agent).get("skills")), agent.name


def test_ac_fix_4_habit_files_belong_to_the_user() -> None:
    template = SKILL / "templates" / "my-habits.instructions.md"
    assert _frontmatter(template)["applyTo"] == "**"
    assert "<!-- tag-evolve:view/file-missing -->" in template.read_text(encoding="utf-8")
    # TAG must never install a file with these names, because an install would replace the user's own.
    assert not list((ROOT / "instructions").glob("my-habits*"))
