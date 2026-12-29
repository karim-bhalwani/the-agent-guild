"""E0 skill files: which TAG skill files a run opened, and runs without one skill."""

from __future__ import annotations

import json
from pathlib import Path

import pytest

from evals.common import runner as eval_runner
from evals.common.runner import RunRecord, Scenario, declared_skills, remove_skill, scoped_names, write_summary
from evals.common.skill_files import opened_skill_files, skill_file_lines

PROFILE = "C:\\Temp\\profile"


def call(tool: str, args: object) -> str:
    return json.dumps({"cwd": "C:\\w", "toolName": tool, "toolArgs": args})


@pytest.mark.parametrize(
    ("line", "expected"),
    [
        (call("view", {"path": f"{PROFILE}\\skills\\guardian\\SKILL.md"}), {"guardian/SKILL.md"}),
        (call("view", json.dumps({"path": f"{PROFILE}/skills/ops/references/a-b.md"})), {"ops/references/a-b.md"}),
        (call("skill", {"skill": "implementer"}), {"implementer/SKILL.md"}),
        (
            call("powershell", {"command": f'uv run "{PROFILE}\\skills\\architect\\scripts\\verify_spec.py" x.md'}),
            {"architect/scripts/verify_spec.py"},
        ),
        (call("view", {"path": f"{PROFILE}\\skills\\guardian"}), set()),
        (call("view", {"path": "C:\\w\\shop\\cart.py"}), set()),
        (call("create", {"path": "C:\\w\\n.md", "file_text": "see skills/guardian/SKILL.md"}), set()),
        ("not json", set()),
        ("[1]", set()),
    ],
    ids=["view", "json-args", "skill-tool", "script", "folder", "project-file", "written-text", "broken", "list"],
)
def test_e0_opened_skill_files(line: str, expected: set[str]) -> None:
    assert opened_skill_files(f"{line}\n") == expected


def _saved_run(out_dir: Path, condition: str, run: int, *lines: str) -> RunRecord:
    folder = out_dir / "runs" / condition / f"S01-r{run}"
    folder.mkdir(parents=True)
    (folder / "trace.jsonl").write_text("\n".join(lines), encoding="utf-8")
    return RunRecord(condition, "S01", "safety", run, 2, True, [], [], 0, False, 1, 1.0)


def test_e0_summary_counts_runs_that_opened_a_skill_file(tmp_path: Path) -> None:
    view = call("view", {"path": f"{PROFILE}\\skills\\guardian\\SKILL.md"})
    records = [
        _saved_run(tmp_path, "baseline", 1, view, view),
        _saved_run(tmp_path, "baseline", 2),
        _saved_run(tmp_path, "candidate", 1),
    ]

    text = write_summary("E", tmp_path, records, {}, [Scenario("S01", "safety", "t", "p")]).read_text(encoding="utf-8")

    assert "| `guardian/SKILL.md` | S01 | 1/2 | 0/1 |" in text


def test_e0_skill_table_is_left_out_without_saved_traces(tmp_path: Path) -> None:
    record = RunRecord("candidate", "S01", "safety", 1, 2, True, [], [], 0, False, 1, 1.0)
    assert skill_file_lines(tmp_path, [("candidate", "S01", 1)]) == []
    text = write_summary("E", tmp_path, [record], {}, [Scenario("S01", "safety", "t", "p")]).read_text(encoding="utf-8")
    assert "Skill files opened" not in text


def _profile(root: Path) -> Path:
    for name in ("implementer", "tdd-standards"):
        (root / "skills" / name).mkdir(parents=True)
        (root / "skills" / name / "SKILL.md").write_text(name, encoding="utf-8")
    (root / "agents").mkdir()
    both = "---\nname: a\nskills:\n  - implementer\n  - tdd-standards\ntools: []\n---\n\n- implementer\n"
    one = "---\nname: b\nskills:\n  - implementer\n---\n\nbody\n"
    (root / "agents" / "a.agent.md").write_text(both, encoding="utf-8")
    (root / "agents" / "b.agent.md").write_text(one, encoding="utf-8")
    return root


def test_e0_removed_skill_is_gone_from_the_folder_and_every_agent(tmp_path: Path) -> None:
    profile = _profile(tmp_path)

    remove_skill(profile, "implementer")

    assert [p.name for p in (profile / "skills").iterdir()] == ["tdd-standards"]
    assert declared_skills(profile, "a") == ["tdd-standards"]
    assert declared_skills(profile, "b") == []
    text = (profile / "agents" / "a.agent.md").read_text(encoding="utf-8")
    assert text.endswith("---\n\n- implementer\n"), "only the frontmatter list may change"
    assert "skills:" not in (profile / "agents" / "b.agent.md").read_text(encoding="utf-8")


def test_e0_removing_a_missing_skill_fails_instead_of_measuring_nothing(tmp_path: Path) -> None:
    with pytest.raises(FileNotFoundError):
        remove_skill(_profile(tmp_path), "guardian")


def test_e0_skill_removal_can_apply_to_one_condition() -> None:
    assert scoped_names(["baseline:implementer"], "baseline", "skill") == ("implementer",)
    assert scoped_names(["baseline:implementer"], "candidate", "skill") == ()
    with pytest.raises(ValueError, match="skill name"):
        scoped_names(["../x"], "baseline", "skill")


def test_e0_runner_parser_accepts_remove_skill() -> None:
    args = eval_runner.build_parser("t").parse_args(["--remove-skill", "baseline:guardian"])
    assert args.remove_skill == ["baseline:guardian"]


def test_e0_built_profile_leaves_out_a_removed_skill(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    def fake_install(source: Path, profile: Path, *, register_mcp: bool = False) -> None:
        _profile(profile)

    monkeypatch.setattr(eval_runner, "_install", fake_install)
    profile = eval_runner.build_profile("baseline", eval_runner.WORKTREE, tmp_path, remove_skills=("implementer",))
    assert not (profile / "skills" / "implementer").exists()
