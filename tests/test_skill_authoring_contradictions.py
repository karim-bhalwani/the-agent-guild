"""Skill text that contradicts itself, another skill, or a current standard must fail strict checks."""

from __future__ import annotations

from pathlib import Path

import pytest

from ci.verify_skill_authoring import Finding, Mode, validate_skills

REPO_ROOT = Path(__file__).resolve().parents[1]
SKILL = """---
name: {name}
description: "Example. USE FOR: tests. DO NOT USE FOR: anything else."
{flags}
---

# Example

{body}

## Verification

Run the check.

## Constraints

None.
"""
DUPLICATE = "SKILL_AUTHORING_DUPLICATE_HEADING"
FALSE_FLAG = "SKILL_AUTHORING_FALSE_FLAG_CLAIM"
SUPERSEDED = "SKILL_AUTHORING_SUPERSEDED_STANDARD"


def _write_skill(root: Path, body: str, *, name: str = "example", flags: str = "user-invocable: true") -> Path:
    skill = root / name / "SKILL.md"
    skill.parent.mkdir()
    skill.write_text(SKILL.format(name=name, flags=flags, body=body), encoding="utf-8")
    return skill


def _findings(root: Path, code: str, mode: Mode = "strict") -> list[Finding]:
    return [finding for finding in validate_skills(root, mode)[1] if finding.code == code]


@pytest.mark.parametrize(("mode", "severity"), [("strict", "failure"), ("compatibility", "warning")])
def test_repeated_section_is_reported_once(tmp_path: Path, mode: Mode, severity: str) -> None:
    _write_skill(tmp_path, "## Ingest\n\nOld.\n\n## Lint\n\nText.\n\n## Ingest\n\nNew.\n\n## 3. Ingest\n\nNewer.")

    findings = _findings(tmp_path, DUPLICATE, mode)

    assert [(f.severity, f.location) for f in findings] == [(severity, "example/SKILL.md")]
    assert "Ingest" in findings[0].message


def test_repeated_subsection_under_one_parent_is_reported(tmp_path: Path) -> None:
    _write_skill(tmp_path, "## Ingest\n\n### Step 1\n\nOld.\n\n### Step 1\n\nNew.")

    assert len(_findings(tmp_path, DUPLICATE)) == 1


@pytest.mark.parametrize(
    "body",
    [
        "## Ingest\n\n### Scripts\n\nOne.\n\n## Lint\n\n### Scripts\n\nTwo.",
        "## Ingest\n\n```text\n## Ingest\n```",
        "## Ingest\n\n~~~text\n## Ingest\n~~~",
        "## Ingest\n\n````markdown\n```text\nx\n```\n## Ingest\n````",
    ],
)
def test_other_parents_and_fenced_text_are_not_duplicates(tmp_path: Path, body: str) -> None:
    _write_skill(tmp_path, body)

    assert _findings(tmp_path, DUPLICATE) == []


@pytest.mark.parametrize(
    ("flags", "reported"),
    [
        ("user-invocable: false", True),
        ("disable-model-invocation: false", True),
        ("disable-model-invocation: true", False),
    ],
)
def test_star_must_match_the_flag_of_the_named_skill(tmp_path: Path, flags: str, reported: bool) -> None:
    _write_skill(tmp_path, "Text.", name="standard", flags=flags)
    _write_skill(tmp_path, "- ★ `<copilot-home>/skills/standard/SKILL.md` - load it.")

    findings = _findings(tmp_path, FALSE_FLAG)

    assert [f.location for f in findings] == (["example/SKILL.md"] if reported else [])


def test_star_on_an_unknown_skill_is_reported(tmp_path: Path) -> None:
    _write_skill(tmp_path, "- ★ `<copilot-home>/skills/missing/SKILL.md` - load it.")

    assert len(_findings(tmp_path, FALSE_FLAG)) == 1


def test_a_plain_reference_needs_no_flag(tmp_path: Path) -> None:
    _write_skill(tmp_path, "Text.", name="standard")
    _write_skill(tmp_path, "- `<copilot-home>/skills/standard/SKILL.md` - load it.")

    assert _findings(tmp_path, FALSE_FLAG) == []


@pytest.mark.parametrize(
    "text",
    [
        "Errors use RFC 7807.",
        "Errors use RFC7807.",
        "- **A02 Cryptographic Failures**: TLS",
        "**Severity**: Critical (A03: Injection)",
        "(A04: Insecure Design)",
        "**A05 Misconfiguration**",
        "A05: Security Misconfiguration",
        "A06 Vulnerable Components",
        "**A10 SSRF**",
        "A11: SSRF/XXE",
        "A02:2025 Cryptographic Failures",
        "Vulnerable and Outdated Components (Top 10)",
        "Identification and authentication failures",
        "Security logging and monitoring failures",
        "| ASI07 | Broken Agent Authentication |",
        "## ASI08: Lack of Human Oversight",
        "ASI09 Agent Communication Manipulation",
        "**ASI10**: Unmonitored Agent Behavior",
        "ASI09: Rogue Agents",
        "ASI08:2026 Insecure Inter-Agent Communication",
    ],
)
def test_superseded_standard_is_reported(tmp_path: Path, text: str) -> None:
    _write_skill(tmp_path, text)

    assert len(_findings(tmp_path, SUPERSEDED)) == 1


@pytest.mark.parametrize(
    "text",
    [
        "Errors use RFC 9457, which obsoletes RFC 7807.",
        "A02 Security Misconfiguration",
        "A03: Software Supply Chain Failures",
        "A04: Cryptographic Failures",
        "A05:2025 Injection",
        "A06 Insecure Design",
        "A10: Mishandling of Exceptional Conditions",
        "A06:2021 Vulnerable and Outdated Components",
        "A03:2021 Injection",
        "| ASI07 | Insecure Inter-Agent Communication |",
        "## ASI08: Cascading Failures",
        "ASI09 Human-Agent Trust Exploitation",
        "**ASI10**: Rogue Agents",
        "ASI02 Tool Misuse; ASI04 supply chain",
        "ASI06 covers stored context, and ASI03/ASI07 cover agent identity.",
    ],
)
def test_current_or_dated_standard_is_accepted(tmp_path: Path, text: str) -> None:
    _write_skill(tmp_path, text)

    assert _findings(tmp_path, SUPERSEDED) == []


@pytest.mark.parametrize("relative", ["references/a.md", "checks/a.md", "scripts/a.py"])
def test_superseded_standard_is_found_in_supporting_files(tmp_path: Path, relative: str) -> None:
    supporting = _write_skill(tmp_path, "Text.").parent / relative
    supporting.parent.mkdir()
    supporting.write_text("# intro\n# RFC 7807\n", encoding="utf-8")

    findings = _findings(tmp_path, SUPERSEDED)

    assert [f.location for f in findings] == [f"example/{relative}"]
    assert "line 2" in findings[0].message


def test_repository_skills_have_no_contradiction_findings() -> None:
    _, findings = validate_skills(REPO_ROOT / "skills", "strict")

    assert [f for f in findings if f.code in {DUPLICATE, FALSE_FLAG, SUPERSEDED}] == []


UNCONDITIONAL = "SKILL_AUTHORING_UNCONDITIONAL_LOAD"


@pytest.mark.parametrize(
    "text",
    [
        "Load the following via `read_file` before using this skill:",
        "Load these before starting:",
        "Load all of the following first.",
    ],
)
def test_dependencies_that_always_load_are_reported(tmp_path: Path, text: str) -> None:
    _write_skill(tmp_path, f"## Dependencies\n\n{text}\n\n- `<copilot-home>/skills/other/SKILL.md` - patterns")

    assert [f.location for f in _findings(tmp_path, UNCONDITIONAL)] == ["example/SKILL.md"]


@pytest.mark.parametrize(
    "body",
    [
        "## Dependencies\n\nLoad each one only when its condition applies.\n\n- `a` - load before changing behavior",
        "## Workflow\n\nLoad the checklist before starting: it lists the inputs.",
    ],
)
def test_conditional_loads_and_other_sections_are_accepted(tmp_path: Path, body: str) -> None:
    _write_skill(tmp_path, body)

    assert _findings(tmp_path, UNCONDITIONAL) == []


def test_repository_skills_load_dependencies_by_condition() -> None:
    _, findings = validate_skills(REPO_ROOT / "skills", "strict")

    assert [f.location for f in findings if f.code == UNCONDITIONAL] == []
