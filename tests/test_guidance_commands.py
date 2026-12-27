"""Tests for ci/verify_guidance_commands.py."""

from pathlib import Path

import pytest

from ci.verify_guidance_commands import find_findings, main


ROOT = Path(__file__).resolve().parents[1]
SHA = "a" * 40


def _write(root: Path, text: str, relative: str = "skills/demo/SKILL.md") -> None:
    path = root / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text, encoding="utf-8")


@pytest.mark.parametrize(
    "line",
    [
        'uv run "${COPILOT_HOME:-$HOME/.copilot}/skills/x.py"',
        "echo ${NAME:-default}",
        "      - uses: actions/checkout@v4",
        "- Use `uses: azure/login@v2` here",
        "uses: actions/checkout@abc1234",
        "uses: docker://alpine:3.20",
        "uses: actions/checkout",
        "Run /design first.",
        "Activate via `/pre-mortem` prompt",
        "Use (/retrospective).",
        "/doc-garden",
        "paths: `/sql-query` slash command",
        r"uv run python skills\demo\scripts\check.py <file.md>",
        "uv run skills/demo/scripts/check.py",
        r"python .\skills\demo\scripts\check.py --all",
        "validate via `python <copilot-home>/skills/demo/scripts/check.py`.",
        'uv run python "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/demo/scripts/check.py"',
    ],
)
def test_reports_finding_with_path_and_line(tmp_path: Path, line: str) -> None:
    _write(tmp_path, f"# Title\n{line}\n")

    findings = find_findings(tmp_path)

    assert len(findings) == 1, findings
    assert findings[0].startswith("skills/demo/SKILL.md:2: ")
    assert "REMEDIATION" in findings[0]


@pytest.mark.parametrize(
    "line",
    [
        'uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/x.py"',
        "if: ${{ github.ref == 'refs/heads/main' }}",
        f"      - uses: actions/checkout@{SHA}  # v7.0.1",
        "      - uses: ./.github/actions/setup",
        "      - uses: docker://alpine@sha256:" + "b" * 64,
        "See docs/design and src/design/module.py or docs/retrospective.md",
        "Route /design/notes and <root>/design",
        "The /designer and /design.md names",
        "This agent uses: read and search tools",
        'uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/demo/scripts/check.py" --all',
        "validate via `uv run <copilot-home>/skills/demo/scripts/check.py`.",
        "The script skills/demo/scripts/check.py reads one file.",
        "uv run --locked python ci/verify_skill_deps.py",
    ],
)
def test_allows_valid_lines(tmp_path: Path, line: str) -> None:
    _write(tmp_path, f"{line}\n")

    assert find_findings(tmp_path) == []


@pytest.mark.parametrize("folder", ["agents", "instructions", "skills"])
def test_scans_each_guidance_folder(tmp_path: Path, folder: str) -> None:
    _write(tmp_path, "Run /design\n", f"{folder}/nested/file.md")

    assert len(find_findings(tmp_path)) == 1


def test_main_exit_codes(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    _write(tmp_path, "clean\n")
    assert main(tmp_path) == 0
    assert capsys.readouterr().out.startswith("PASS: ")

    _write(tmp_path, "Run /design\n")
    assert main(tmp_path) == 1
    assert "FAIL: skills/demo/SKILL.md:1: " in capsys.readouterr().err


def test_repository_guidance_passes() -> None:
    assert find_findings(ROOT) == []
