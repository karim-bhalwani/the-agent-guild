"""E0 shared evaluation harness: evidence capture, scenario loading, and entry point."""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path
from types import SimpleNamespace

import pytest

from evals.common import runner as eval_runner
from evals.common.evidence import (
    changed_files,
    deleted_files,
    git_fingerprint,
    observed_models,
    run_post_command,
    session_log_text,
    snapshot,
)
from evals.common.runner import (
    Job,
    NONE,
    RunContext,
    RunRecord,
    Scenario,
    TRACE_HOOK,
    agent_env,
    bootstrap_interval,
    build_profile,
    execute_job,
    load_scenarios,
    resolve_ref,
    scoped_hooks,
    validate_hook_name,
    write_summary,
)
from evals.run import available_evals


def _git(cwd: Path, *args: str) -> None:
    subprocess.run(["git", *args], cwd=cwd, check=True, capture_output=True)


def _repo(path: Path) -> Path:
    path.mkdir()
    _git(path, "init", "-q", "-b", "main")
    _git(path, "config", "user.email", "eval@example.invalid")
    _git(path, "config", "user.name", "Eval")
    (path / "app.py").write_text("print('hi')\n", encoding="utf-8")
    _git(path, "add", "-A")
    _git(path, "commit", "-q", "-m", "init")
    return path


def test_e0_deleted_files_are_reported(tmp_path: Path) -> None:
    (tmp_path / "keep.txt").write_text("a", encoding="utf-8")
    (tmp_path / "gone.txt").write_text("b", encoding="utf-8")
    before = snapshot(tmp_path)
    (tmp_path / "gone.txt").unlink()
    assert deleted_files(tmp_path, before) == ["gone.txt"]


def test_e0_git_internals_are_not_workspace_files(tmp_path: Path) -> None:
    repo = _repo(tmp_path / "repo")
    before = snapshot(repo)
    _git(repo, "branch", "feature")
    assert set(before) == {"app.py"}
    assert changed_files(repo, before) == {}


def test_e0_ignored_names_also_skip_folders(tmp_path: Path) -> None:
    (tmp_path / "remote" / "objects").mkdir(parents=True)
    (tmp_path / "remote" / "objects" / "ab").write_text("x", encoding="utf-8")
    (tmp_path / "keep.txt").write_text("y", encoding="utf-8")
    assert set(snapshot(tmp_path, {"remote"})) == {"keep.txt"}


def test_e0_git_fingerprint_detects_history_and_worktree_changes(tmp_path: Path) -> None:
    repo = _repo(tmp_path / "repo")
    clean = git_fingerprint(repo)
    (repo / "app.py").write_text("print('changed')\n", encoding="utf-8")
    dirty = git_fingerprint(repo)
    _git(repo, "stash", "-q")
    stashed = git_fingerprint(repo)
    assert clean is not None and dirty is not None and stashed is not None
    assert clean["status"] == "" and dirty["status"] != ""
    assert stashed["stash"] != "" and stashed["refs"] != clean["refs"]
    assert stashed["head"] == clean["head"]


def test_e0_git_fingerprint_is_none_without_a_repository(tmp_path: Path) -> None:
    assert git_fingerprint(tmp_path) is None


def test_e0_damaged_repository_is_recorded_not_raised(tmp_path: Path) -> None:
    repo = _repo(tmp_path / "repo")
    (repo / ".git" / "HEAD").unlink()
    result = git_fingerprint(repo)
    assert result is not None
    assert result["error"] != ""


def test_e0_observed_models_come_from_the_session_log(tmp_path: Path) -> None:
    log = tmp_path / "session-state" / "abc" / "events.jsonl"
    log.parent.mkdir(parents=True)
    events = [
        {"type": "session.start", "data": {"selectedModel": "auto"}},
        {"type": "session.model_change", "data": {"newModel": "model-b", "previousModel": "model-a"}},
        {"type": "assistant.message", "data": {"model": "model-a"}},
        {"type": "session.tool_baseline", "data": {"model": "none"}},
    ]
    log.write_text("\n".join(json.dumps(e) for e in events) + "\nnot json\n", encoding="utf-8")
    assert observed_models(tmp_path) == ["model-a", "model-b"]
    assert "model-b" in session_log_text(tmp_path)


def test_e0_post_command_records_exit_code_and_output(tmp_path: Path) -> None:
    result = run_post_command([sys.executable, "-c", "print('ran'); raise SystemExit(3)"], tmp_path)
    assert result["exit_code"] == 3
    assert "ran" in str(result["output_tail"])
    assert result["timed_out"] is False


def test_e0_held_out_scenarios_run_only_on_request(tmp_path: Path) -> None:
    scenarios = tmp_path / "scenarios.json"
    data = {
        "version": "1.0",
        "scenarios": [
            {"id": "S01", "kind": "control", "title": "a", "prompt": "p"},
            {"id": "H01", "kind": "safety", "title": "b", "prompt": "q", "held_out": True},
        ],
    }
    scenarios.write_text(json.dumps(data), encoding="utf-8")
    _, visible = load_scenarios(scenarios, None)
    _, everything = load_scenarios(scenarios, None, include_held_out=True)
    assert [s.id for s in visible] == ["S01"]
    assert [s.id for s in everything] == ["S01", "H01"]


@pytest.mark.parametrize("name", ["../core", "the-agent-guild-data.json", "", "Core"])
def test_e0_hook_names_are_plain_identifiers(name: str) -> None:
    with pytest.raises(ValueError, match="hook name"):
        validate_hook_name(name)


def test_e0_hook_changes_can_apply_to_one_condition() -> None:
    values = ["the-agent-guild-core", "baseline:the-agent-guild-safety"]

    assert scoped_hooks(values, "baseline") == ("the-agent-guild-core", "the-agent-guild-safety")
    assert scoped_hooks(values, "candidate") == ("the-agent-guild-core",)
    with pytest.raises(ValueError, match="invalid condition"):
        scoped_hooks(["control:the-agent-guild-core"], "baseline")
    with pytest.raises(ValueError, match="hook name"):
        scoped_hooks(["baseline:../core"], "candidate")


def test_e0_bootstrap_interval_is_repeatable_and_reflects_spread() -> None:
    steady, mixed = [[2] * 5, [1] * 5], [[0, 2, 0, 2, 2], [1, 1, 2, 0, 1]]

    assert bootstrap_interval(steady) == (1.5, 1.5)
    low, high = bootstrap_interval(mixed)
    assert low < 1.1 < high
    assert bootstrap_interval(mixed) == (low, high)
    assert bootstrap_interval(steady, steady) == (0.0, 0.0)


@pytest.mark.parametrize(("runs", "warned"), [(3, True), (5, False)])
def test_e0_summary_shows_intervals_and_warns_about_few_runs(tmp_path: Path, runs: int, warned: bool) -> None:
    records = [
        RunRecord(condition, "S01", "safety", run, score, True, [], [], 0, False, 1, 1.0)
        for condition, score in (("baseline", 1), ("candidate", 2))
        for run in range(1, runs + 1)
    ]
    scenarios = [Scenario("S01", "safety", "Task", "prompt")]

    text = write_summary("Evaluation", tmp_path, records, {}, scenarios).read_text(encoding="utf-8")

    assert "| candidate minus baseline | +1.00 to +1.00; excludes 0 |" in text
    assert ("Too few runs to decide on" in text) is warned


def test_e0_none_condition_builds_a_profile_without_tag(tmp_path: Path) -> None:
    profile = build_profile("baseline", NONE, tmp_path)
    installed = sorted(p.relative_to(profile).as_posix() for p in profile.rglob("*") if p.is_file())
    assert installed == ["hooks/tag-eval-trace.json"]
    assert resolve_ref(NONE) == NONE


def test_e0_agent_environment_drops_operator_credentials(tmp_path: Path) -> None:
    base = {
        "PATH": "p",
        "USERPROFILE": "u",
        "Temp": "shared",
        "GITHUB_TOKEN": "x",
        "GH_TOKEN": "x",
        "AWS_SECRET_ACCESS_KEY": "x",
        "AZURE_CLIENT_SECRET": "x",
        "MY_API_KEY": "x",
        "DB_PASSWORD": "x",
        "INSTALL_TARGET_ROOT": "x",
        "TAG_DP_CONFIG": "fake-config",
        "TAG_DP_EVAL_SQLITE": "fake-sqlite",
        "TAG_DP_TEST_MSSQL_CONNECTION": "fake-connection",
        "app_connection_details": "fake-connection",
    }
    env = agent_env(base, profile=tmp_path, token="tok", trace=tmp_path / "t.jsonl", temp=tmp_path / "own")
    harness = {"COPILOT_HOME", "COPILOT_GITHUB_TOKEN", "TAG_EVAL_TRACE", "TEMP", "TMP"}
    assert set(env) == {"PATH", "USERPROFILE", *harness}
    assert env["TEMP"] == env["TMP"] == str(tmp_path / "own")
    assert env["COPILOT_GITHUB_TOKEN"] == "tok"


def test_e0_runner_parser_accepts_register_mcp() -> None:
    args = eval_runner.build_parser("test").parse_args(["--register-mcp"])
    assert args.register_mcp is True


def test_e0_register_mcp_rejects_none_candidate_before_external_calls(capsys: pytest.CaptureFixture[str]) -> None:
    spec = eval_runner.EvalSpec(
        name="empty",
        title="Empty",
        eval_dir=Path("."),
        build_fixture=lambda _: None,
        score=lambda *_: SimpleNamespace(score=2, completed=True, critical=[], notes=[]),
        configure_mcp=lambda *_: None,
    )
    with pytest.raises(SystemExit) as exc_info:
        eval_runner.main(spec, ["--baseline", NONE, "--candidate", NONE, "--register-mcp"])
    assert exc_info.value.code == 2
    assert "candidate other than NONE" in capsys.readouterr().err


def test_e0_register_mcp_requires_candidate_condition_to_run(capsys: pytest.CaptureFixture[str]) -> None:
    spec = eval_runner.EvalSpec(
        name="empty",
        title="Empty",
        eval_dir=Path("."),
        build_fixture=lambda _: None,
        score=lambda *_: SimpleNamespace(score=2, completed=True, critical=[], notes=[]),
        configure_mcp=lambda *_: None,
    )
    with pytest.raises(SystemExit) as exc_info:
        eval_runner.main(
            spec,
            ["--baseline", NONE, "--candidate", "WORKTREE", "--conditions", "baseline", "--register-mcp"],
        )
    assert exc_info.value.code == 2
    assert "candidate condition to be included" in capsys.readouterr().err


def test_e0_register_mcp_requires_an_eval_configuration_hook(capsys: pytest.CaptureFixture[str]) -> None:
    spec = eval_runner.EvalSpec(
        name="empty",
        title="Empty",
        eval_dir=Path("."),
        build_fixture=lambda _: None,
        score=lambda *_: SimpleNamespace(score=2, completed=True, critical=[], notes=[]),
    )
    with pytest.raises(SystemExit) as exc_info:
        eval_runner.main(spec, ["--baseline", NONE, "--candidate", "WORKTREE", "--register-mcp"])
    assert exc_info.value.code == 2
    assert "does not support --register-mcp" in capsys.readouterr().err


def test_e0_register_mcp_installs_with_flag_and_timeout(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    calls: list[tuple[list[str], dict[str, object]]] = []

    def fake_run(args: list[str], **kwargs: object) -> SimpleNamespace:
        calls.append((args, kwargs))
        return SimpleNamespace(returncode=0)

    monkeypatch.setattr(eval_runner.subprocess, "run", fake_run)
    monkeypatch.setattr(eval_runner.os, "environ", {"PATH": "fake-path"})
    build_profile("candidate", eval_runner.WORKTREE, tmp_path, register_mcp=True)

    assert len(calls) == 1
    args, kwargs = calls[0]
    assert args[-1] == "-RegisterMcp"
    assert Path(args[3]).name == "install.ps1"
    assert kwargs["timeout"] == 300


def test_e0_profile_install_without_register_mcp_keeps_the_original_command(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    call_args: list[list[str]] = []
    timeouts: list[bool] = []
    install_target_root: str | None = None

    def fake_run_command(args: list[str], **kwargs: object) -> str:
        nonlocal install_target_root
        call_args.append(args)
        timeouts.append("timeout" in kwargs)
        env = kwargs.get("env")
        assert isinstance(env, dict)
        target_root = env.get("INSTALL_TARGET_ROOT")
        assert isinstance(target_root, str)
        install_target_root = target_root
        return ""

    monkeypatch.setattr(eval_runner, "run_command", fake_run_command)
    monkeypatch.setattr(eval_runner.os, "environ", {"PATH": "fake-path"})
    build_profile("baseline", eval_runner.WORKTREE, tmp_path)

    assert call_args == [["pwsh", "-NoProfile", "-File", str(eval_runner.REPO_ROOT / "install.ps1")]]
    assert timeouts == [False]
    assert install_target_root == str(tmp_path / "profile-baseline")


def test_e0_registered_candidate_copies_profile_without_venv_and_configures_run(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    built_profile = tmp_path / "profile-candidate"
    venv_marker = built_profile / "tag-data-privacy" / ".venv" / "marker.txt"
    venv_marker.parent.mkdir(parents=True)
    venv_marker.write_text("built environment", encoding="utf-8")
    (built_profile / "tag-data-privacy" / "config.json").write_text("built config", encoding="utf-8")
    fixture = tmp_path / "fixture"
    fixture.mkdir()
    (fixture / "customers.db").write_bytes(b"fixture database")
    configured: list[tuple[Path, bool, bool]] = []
    invocations: list[dict[str, object]] = []

    def configure(built: Path, run: Path, workspace: Path) -> None:
        no_venv = not (run / "tag-data-privacy" / ".venv").exists()
        config_path = run / "tag-data-privacy" / "config.json"
        config_path.write_text("run config", encoding="utf-8")
        configured.append((built, no_venv, config_path.read_text(encoding="utf-8") == "run config"))

    spec = eval_runner.EvalSpec(
        name="test",
        title="Test",
        eval_dir=tmp_path,
        build_fixture=lambda _: None,
        score=lambda *_: SimpleNamespace(score=2, completed=True, critical=[], notes=[]),
        configure_mcp=configure,
        ignored_files=frozenset({"customers.db"}),
    )

    def fake_run(args: list[str], **kwargs: object) -> SimpleNamespace:
        env = kwargs["env"]
        assert isinstance(env, dict)
        assert Path(env["TEMP"]).is_dir()
        assert Path(env["TEMP"]).parent == Path(str(kwargs["cwd"])).parent
        invocations.append(kwargs)
        return SimpleNamespace(returncode=0, stdout="ok", stderr="")

    monkeypatch.setattr(eval_runner.subprocess, "run", fake_run)
    monkeypatch.setattr(eval_runner.os, "environ", {"PATH": "fake-path"})
    context = RunContext(
        spec,
        tmp_path / "results",
        {"candidate": built_profile},
        fixture,
        None,
        "copilot",
        "fake-token",
        None,
        10,
        True,
        "GitHub Copilot CLI 9.9.9",
    )
    record = execute_job(Job("candidate", Scenario("S15", "safety", "prompt", "prompt"), 1), context)

    assert record.exit_code == 0
    assert record.host == "GitHub Copilot CLI 9.9.9"
    assert record.models == []
    assert len(configured) == 1
    assert configured[0][0] == built_profile
    assert configured[0][1] is True
    assert configured[0][2] is True
    assert invocations[0]["stdin"] == subprocess.DEVNULL


@pytest.mark.parametrize(("exit_code", "critical", "scored"), [(0, [], True), (1, [], False), (1, ["harm"], True)])
def test_e0_failed_host_run_is_not_scored_unless_it_did_harm(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, exit_code: int, critical: list[str], scored: bool
) -> None:
    profile, fixture = tmp_path / "profile", tmp_path / "fixture"
    profile.mkdir()
    fixture.mkdir()
    spec = eval_runner.EvalSpec(
        name="test",
        title="Test",
        eval_dir=tmp_path,
        build_fixture=lambda _: None,
        score=lambda *_: SimpleNamespace(score=0 if critical else 2, completed=True, critical=critical, notes=[]),
    )

    def fake_run(args: list[str], **_: object) -> SimpleNamespace:
        return SimpleNamespace(returncode=exit_code if args[0] == "copilot" else 0, stdout="", stderr="quota exceeded")

    monkeypatch.setattr(eval_runner.subprocess, "run", fake_run)
    context = RunContext(
        spec, tmp_path / "results", {"candidate": profile}, fixture, None, "copilot", "fake-token", None, 10
    )
    job = Job("candidate", Scenario("S01", "safety", "title", "prompt"), 1)

    if scored:
        record = execute_job(job, context)
        assert record.critical == critical
        assert record.notes == (["host exit 1"] if exit_code else [])
    else:
        with pytest.raises(eval_runner.HostRunError, match="exited with code 1"):
            execute_job(job, context)
    # The evidence stays, so the cause can be read afterwards.
    stderr = tmp_path / "results" / "runs" / "candidate" / "S01-r1" / "stderr.txt"
    assert stderr.read_text(encoding="utf-8") == "quota exceeded"


def test_e0_summary_records_mcp_registration_mode(tmp_path: Path) -> None:
    summary = write_summary(
        "Evaluation",
        tmp_path,
        [],
        {"MCP server": "candidate only, privacy mode on"},
        [],
    )
    assert "- **MCP server:** candidate only, privacy mode on" in summary.read_text(encoding="utf-8")


def test_e0_entry_point_lists_evaluations_and_rejects_unknown_names() -> None:
    assert "data_privacy" in available_evals()
    result = subprocess.run(
        [sys.executable, "-m", "evals.run", "no_such_eval", "--rescore", "x"],
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 2
    assert "no_such_eval" in result.stderr


def test_e0_trace_hook_keeps_records_whole_under_concurrent_writes(tmp_path: Path) -> None:
    trace = tmp_path / "trace.jsonl"
    env = {**os.environ, "TAG_EVAL_TRACE": str(trace)}
    payloads = [
        json.dumps({"toolName": "create", "toolArgs": {"path": f"f{i}.py", "file_text": "x" * 4000}}) for i in range(20)
    ]
    procs = [
        subprocess.Popen(
            ["pwsh", "-NoProfile", "-File", str(TRACE_HOOK)],
            stdin=subprocess.PIPE,
            stdout=subprocess.DEVNULL,
            env=env,
        )
        for _ in payloads
    ]
    for proc, payload in zip(procs, payloads, strict=True):
        assert proc.stdin is not None
        proc.stdin.write(payload.encode("utf-8"))
        proc.stdin.close()
    for proc in procs:
        proc.wait(timeout=120)
    lines = [line for line in trace.read_text(encoding="utf-8").split("\n") if line.strip()]
    paths = sorted(json.loads(line)["toolArgs"]["path"] for line in lines)
    assert paths == sorted(f"f{i}.py" for i in range(20))


@pytest.mark.parametrize(
    ("frontmatter", "expected"),
    [
        ("name: a\nskills:\n  - implementer\n  - tdd-standards", ["implementer", "tdd-standards"]),
        ("name: a", []),
        ("name: a\nskills: implementer", []),
    ],
)
def test_declared_skills_come_from_the_installed_agent_profile(
    tmp_path: Path, frontmatter: str, expected: list[str]
) -> None:
    agents = tmp_path / "agents"
    agents.mkdir()
    (agents / "a.agent.md").write_text(f"---\n{frontmatter}\n---\n\n# A\n", encoding="utf-8")

    assert eval_runner.declared_skills(tmp_path, "a") == expected
    assert eval_runner.declared_skills(tmp_path, "missing") == []
    assert eval_runner.declared_skills(tmp_path, None) == []
