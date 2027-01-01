from __future__ import annotations

import json
import shutil
from collections.abc import Callable
from pathlib import Path

import pytest

from ci import agent_boundary_proofs

ROOT = Path(__file__).resolve().parents[1]
AGENTS_DIR = ROOT / "agents"
EXPECTED_TOOLS = {
    "debug-detective": ["read", "search", "execute", "web", "agent"],
    "brownfield-discovery": ["read", "search", "edit", "execute", "web", "todo", "agent"],
    "data-analyst": [
        "read",
        "search",
        "edit",
        "web",
        "todo",
        "agent",
        "tag-data-privacy/list_sources",
        "tag-data-privacy/list_tables",
        "tag-data-privacy/describe_table",
        "tag-data-privacy/list_relationships",
        "tag-data-privacy/check_query",
        "tag-data-privacy/list_extracts",
        "tag-data-privacy/read_extract",
        "tag-data-privacy/create_synthetic",
        "tag-data-privacy/query_synthetic",
    ],
}


def _set_frontmatter_list(path: Path, field: str, values: list[str]) -> None:
    lines = path.read_text(encoding="utf-8").splitlines(keepends=True)
    field_index = next(index for index, line in enumerate(lines) if line == f"{field}:\n")
    end_index = field_index + 1
    while end_index < len(lines) and lines[end_index].startswith("  - "):
        end_index += 1
    lines[field_index:end_index] = [f"{field}:\n", *(f"  - {'"*"' if value == '*' else value}\n" for value in values)]
    path.write_text("".join(lines), encoding="utf-8")


def _copy_profiles(tmp_path: Path) -> None:
    for profile_path in AGENTS_DIR.glob("*.agent.md"):
        shutil.copy2(profile_path, tmp_path / profile_path.name)
    for profile_name, tools in EXPECTED_TOOLS.items():
        profile_path = tmp_path / f"{profile_name}.agent.md"
        _set_frontmatter_list(profile_path, "tools", tools)
        _set_frontmatter_list(profile_path, "agents", ["researcher"])


def test_ac_101_debug_detective_keeps_execute_without_edit() -> None:
    profile_path = AGENTS_DIR / "debug-detective.agent.md"
    profile = agent_boundary_proofs._read_frontmatter(profile_path)
    body = " ".join(profile_path.read_text(encoding="utf-8").casefold().split())

    assert profile.get("tools") == EXPECTED_TOOLS["debug-detective"]
    assert profile.get("agents") == ["researcher"]
    assert "rerun the original reproducer only" in body
    assert "instructions do not enforce command or filesystem restrictions" in body
    assert "`execute` is only for running existing tests, builds, and read-only diagnostics" in body
    assert "if a needed diagnostic is denied, report the command to the user instead of working around" in body


def test_ac_102_brownfield_discovery_preserves_construct_workflow() -> None:
    profile_path = AGENTS_DIR / "brownfield-discovery.agent.md"
    profile = agent_boundary_proofs._read_frontmatter(profile_path)
    body = " ".join(profile_path.read_text(encoding="utf-8").casefold().split())

    assert profile.get("tools") == EXPECTED_TOOLS["brownfield-discovery"]
    assert profile.get("agents") == ["researcher"]
    assert "scaffold_construct.py" in body
    assert "verify_construct.py" in body
    assert "instructions do not enforce command or filesystem restrictions" in body


def test_ac_103_data_analyst_preserves_sql_artifact_workflow() -> None:
    profile_path = AGENTS_DIR / "data-analyst.agent.md"
    profile = agent_boundary_proofs._read_frontmatter(profile_path)
    body = " ".join(profile_path.read_text(encoding="utf-8").casefold().split())

    assert profile.get("tools") == EXPECTED_TOOLS["data-analyst"]
    assert profile.get("agents") == ["researcher"]
    assert ".copilot/artifacts/queries/" in body
    assert ".copilot/state/session_state.md" in body
    assert "instructions do not enforce command or filesystem restrictions" in body


def test_ac_106_data_analyst_privacy_guidance_is_conditional_and_complete() -> None:
    agent_path = AGENTS_DIR / "data-analyst.agent.md"
    skill_path = ROOT / "skills" / "data-analyst" / "SKILL.md"
    instruction_path = ROOT / "instructions" / "data-privacy-safety.instructions.md"
    agent = " ".join(agent_path.read_text(encoding="utf-8").casefold().split())
    skill = " ".join(skill_path.read_text(encoding="utf-8").casefold().split())
    instructions = " ".join(instruction_path.read_text(encoding="utf-8").casefold().replace("`", "").split())

    for body in (agent, skill):
        assert "when the tag-data-privacy tools are available" in body
        assert "list_sources" in body
        assert "check_query" in body
        assert "does not execute" in body
        assert "summary" in body and "pasted rows" in body
        assert "synthetic" in body and "fake" in body and "real data" in body
        assert "read_extract" in body and "file tools" in body
        assert "denied:" in body and "work around" in body
        assert "without these tools" in body and "current workflow unchanged" in body
    assert "never assume database connectivity from the agent" not in agent
    assert "never sees results" not in skill
    assert "does not execute queries in any environment" not in agent
    assert "does not run delivered sql against the real database" in skill
    assert "before reading data" in instructions
    assert "when tag-data-privacy tools are available" in instructions
    assert "without these tools" in instructions and "current workflow unchanged" in instructions


@pytest.mark.parametrize(
    ("profile_name", "field", "action", "value"),
    [
        ("debug-detective", "tools", "add", "edit"),
        ("brownfield-discovery", "tools", "remove", "execute"),
        ("data-analyst", "tools", "add", "execute"),
        ("brownfield-discovery", "agents", "replace", "senior-developer"),
    ],
)
def test_ac_104_configuration_proof_reports_permission_drift(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
    profile_name: str,
    field: str,
    action: str,
    value: str,
) -> None:
    _copy_profiles(tmp_path)

    violating_profile = tmp_path / f"{profile_name}.agent.md"
    profile = agent_boundary_proofs._read_frontmatter(violating_profile)
    values = profile.get(field)
    assert isinstance(values, list)
    if action == "add":
        values.append(value)
    elif action == "remove":
        values.remove(value)
    else:
        values[:] = [value]
    _set_frontmatter_list(violating_profile, field, values)
    monkeypatch.setattr(agent_boundary_proofs, "AGENTS_DIR", tmp_path)

    result = agent_boundary_proofs.main()
    captured = capsys.readouterr()

    assert result == 1
    expected = ", ".join(EXPECTED_TOOLS[profile_name]) if field == "tools" else "researcher only"
    assert f"FAIL: {profile_name}: {field} must be {expected}" in captured.err


def test_ac_105_profile_instructions_do_not_claim_runtime_enforcement() -> None:
    for profile_name in EXPECTED_TOOLS:
        body = " ".join((AGENTS_DIR / f"{profile_name}.agent.md").read_text(encoding="utf-8").casefold().split())

        assert "agent-policy" not in body
        assert "instructions do not enforce command or filesystem restrictions" in body
        assert "terminal approvals and sandboxing are separate host controls" in body


def test_senior_developer_may_delegate_to_researcher_and_guardian_only() -> None:
    profile_path = AGENTS_DIR / "senior-developer.agent.md"
    profile = agent_boundary_proofs._read_frontmatter(profile_path)
    body = " ".join(profile_path.read_text(encoding="utf-8").casefold().split())

    assert profile.get("agents") == ["researcher", "guardian"]
    assert "do not include your own conclusions" in body
    assert "save the returned report verbatim" in body


def test_only_senior_developer_may_delegate_to_guardian() -> None:
    for path in AGENTS_DIR.glob("*.agent.md"):
        agents = agent_boundary_proofs._read_frontmatter(path).get("agents") or []
        assert isinstance(agents, list)
        assert ("guardian" in agents) == (path.name == "senior-developer.agent.md"), path.name


@pytest.mark.parametrize(
    ("profile_name", "agents"),
    [
        ("senior-developer", ["researcher"]),
        ("senior-developer", ["researcher", "guardian", "release-manager"]),
        ("data-engineer", ["researcher", "guardian"]),
    ],
)
def test_configuration_proof_reports_delegation_drift(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
    profile_name: str,
    agents: list[str],
) -> None:
    _copy_profiles(tmp_path)
    monkeypatch.setattr(agent_boundary_proofs, "AGENTS_DIR", tmp_path)
    assert agent_boundary_proofs.main() == 0
    capsys.readouterr()

    _set_frontmatter_list(tmp_path / f"{profile_name}.agent.md", "agents", agents)

    assert agent_boundary_proofs.main() == 1
    assert f"FAIL: {profile_name}: agents must be" in capsys.readouterr().err


def _write_boundaries(path: Path, edit: Callable[[dict[str, dict[str, list[str]]]], None]) -> None:
    data = json.loads(agent_boundary_proofs.BOUNDARIES_PATH.read_text(encoding="utf-8"))
    edit(data["agents"])
    path.write_text(json.dumps(data), encoding="utf-8")


@pytest.mark.parametrize(
    ("skills", "message"),
    [
        (["implementer"], "senior-developer: skills must be implementer, tdd-standards"),
        (["implementer", "no-such-skill"], "senior-developer: preloaded skill 'no-such-skill' does not exist"),
        (["implementer", "ops"], "senior-developer: body must also name the path of preloaded skill 'ops'"),
    ],
)
def test_preloaded_skills_are_proven(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
    skills: list[str],
    message: str,
) -> None:
    _copy_profiles(tmp_path)
    monkeypatch.setattr(agent_boundary_proofs, "AGENTS_DIR", tmp_path)
    _set_frontmatter_list(tmp_path / "senior-developer.agent.md", "skills", skills)

    assert agent_boundary_proofs.main() == 1
    assert f"FAIL: {message}" in capsys.readouterr().err


def test_a_preloaded_skill_must_be_enabled_for_the_model(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    shutil.copytree(ROOT / "skills", tmp_path / "skills", ignore=shutil.ignore_patterns("__pycache__"))
    skill = tmp_path / "skills" / "tdd-standards" / "SKILL.md"
    text = skill.read_text(encoding="utf-8")
    skill.write_text(text.replace("license:", "disable-model-invocation: true\nlicense:", 1), encoding="utf-8")
    monkeypatch.setattr(agent_boundary_proofs, "SKILLS_DIR", tmp_path / "skills")

    assert agent_boundary_proofs.main() == 1
    assert "senior-developer: preloaded skill 'tdd-standards' is disabled for the model" in capsys.readouterr().err


@pytest.mark.parametrize(
    ("profile_name", "field", "values", "message"),
    [
        ("guardian", "tools", ["read", "search", "web", "edit"], "guardian: must not have edit"),
        ("researcher", "tools", ["web", "search", "read", "execute"], "researcher: must not have execute"),
        ("data-engineer", "agents", ["researcher", "guardian"], "data-engineer: must not start guardian"),
        ("architect", "tools", ["*"], "architect: must list its tools, without wildcards"),
    ],
)
def test_editing_the_boundary_file_cannot_lift_an_invariant(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
    profile_name: str,
    field: str,
    values: list[str],
    message: str,
) -> None:
    _copy_profiles(tmp_path)
    boundaries = tmp_path / "agent-boundaries.json"
    _write_boundaries(boundaries, lambda agents: agents[profile_name].__setitem__(field, values))
    monkeypatch.setattr(agent_boundary_proofs, "AGENTS_DIR", tmp_path)
    monkeypatch.setattr(agent_boundary_proofs, "BOUNDARIES_PATH", boundaries)
    _set_frontmatter_list(tmp_path / f"{profile_name}.agent.md", field, values)

    assert agent_boundary_proofs.main() == 1
    assert f"FAIL: {message}" in capsys.readouterr().err


@pytest.mark.parametrize(
    ("subagents", "failures"),
    [
        (
            {"debug-detective": ["senior-developer"]},
            ["debug-detective: must not reach edit through senior-developer"],
        ),
        (
            {"debug-detective": ["architect"], "architect": ["debug-detective"]},
            ["debug-detective: must not reach edit through architect"],
        ),
        (
            {"debug-detective": ["no-such-agent"]},
            ["debug-detective: reaches no-such-agent, which has no profile, so its tools are unknown"],
        ),
    ],
)
def test_a_subagent_cannot_lend_a_forbidden_tool(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
    subagents: dict[str, list[str]],
    failures: list[str],
) -> None:
    _copy_profiles(tmp_path)
    boundaries = tmp_path / "agent-boundaries.json"

    def allow(agents: dict[str, dict[str, list[str]]]) -> None:
        for name, values in subagents.items():
            agents[name]["agents"] = values

    _write_boundaries(boundaries, allow)
    for name, values in subagents.items():
        _set_frontmatter_list(tmp_path / f"{name}.agent.md", "agents", values)
    monkeypatch.setattr(agent_boundary_proofs, "AGENTS_DIR", tmp_path)
    monkeypatch.setattr(agent_boundary_proofs, "BOUNDARIES_PATH", boundaries)

    assert agent_boundary_proofs.main() == 1
    assert capsys.readouterr().err.splitlines() == [f"FAIL: {failure}" for failure in failures]


def test_a_forbidden_tool_is_found_at_any_depth() -> None:
    profiles: dict[str, dict[str, object]] = {
        "data-analyst": {"tools": ["read", "agent"], "agents": ["planner"]},
        "planner": {"tools": ["read", "agent"], "agents": ["data-analyst", "runner"]},
        "runner": {"tools": ["read", "execute"]},
    }

    assert agent_boundary_proofs._reach_failures("data-analyst", profiles) == [
        "data-analyst: must not reach execute through planner > runner"
    ]
    assert agent_boundary_proofs._reach_failures("planner", profiles) == []


def test_every_profile_is_listed_once(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    boundaries = tmp_path / "agent-boundaries.json"

    def rename(agents: dict[str, dict[str, list[str]]]) -> None:
        agents["ghost"] = agents.pop("architect")

    _write_boundaries(boundaries, rename)
    monkeypatch.setattr(agent_boundary_proofs, "BOUNDARIES_PATH", boundaries)

    assert agent_boundary_proofs.main() == 1
    err = capsys.readouterr().err
    assert "FAIL: architect: not listed in agent-boundaries.json" in err
    assert "FAIL: ghost: listed in agent-boundaries.json but has no profile" in err
