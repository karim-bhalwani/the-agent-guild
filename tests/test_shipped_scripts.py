"""Every shipped skill script must start in a user's Python project and leave that project alone."""

import ast
import os
import shutil
import subprocess
import sys
import tomllib
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROJECT = '[project]\nname = "example"\nversion = "0"\nrequires-python = ">=3.12"\ndependencies = []\n'

# This one works on the data and packages of the user's project, so it has no header.
USES_PROJECT_PACKAGES = {"model_eval_report.py"}
# Packages whose import name differs from the name to install.
PACKAGES = {"yaml": "pyyaml", "sklearn": "scikit-learn"}


def _environment() -> dict[str, str]:
    environment = {name: value for name, value in os.environ.items() if name not in ("VIRTUAL_ENV", "PYTHONPATH")}
    return environment | {"PYTHONDONTWRITEBYTECODE": "1"}


def _start(script: Path, folder: Path, environment: dict[str, str]) -> str:
    """Run one script in a new Python project and return what went wrong, or an empty string."""
    folder.mkdir(parents=True)
    # Without a header (PEP 723) in the script, uv installs the user's project first.
    (folder / "pyproject.toml").write_text(PROJECT, encoding="utf-8")
    result = subprocess.run(
        ["uv", "run", str(script), "--help"],
        cwd=folder,
        env=environment,
        stdin=subprocess.DEVNULL,
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        timeout=120,
        check=False,
    )
    # Scripts without arguments ignore --help and may report findings, so the exit code alone says little.
    started = result.returncode in (0, 1) and "Traceback" not in result.stderr
    if not started:
        return f"{script.name} exit {result.returncode}: {result.stderr[-600:]}"
    if script.name in USES_PROJECT_PACKAGES:
        return ""
    left = [name for name in (".venv", "uv.lock") if (folder / name).exists()]
    return f"{script.name} left {left} in the user's project" if left else ""


def test_every_shipped_script_starts_in_a_user_project_and_leaves_it_alone(tmp_path: Path) -> None:
    profile = tmp_path / "profile"
    shutil.copytree(ROOT / "skills", profile / "skills", ignore=shutil.ignore_patterns("__pycache__"))
    scripts = sorted(path for path in (profile / "skills").rglob("*.py") if path.parent.name == "scripts")
    assert len(scripts) > 15
    environment = _environment()
    with ThreadPoolExecutor(max_workers=4) as pool:
        problems = pool.map(
            lambda item: _start(item[1], tmp_path / "work" / str(item[0]), environment), enumerate(scripts)
        )
        assert [problem for problem in problems if problem] == []


def test_every_package_a_script_imports_is_in_its_header() -> None:
    # Some scripts import inside a function, so starting them does not show a missing package.
    scripts = sorted(path for path in (ROOT / "skills").rglob("*.py") if path.parent.name == "scripts")
    for script in scripts:
        if script.name in USES_PROJECT_PACKAGES:
            continue
        source = script.read_text(encoding="utf-8")
        header = source.partition("# /// script\n")[2].partition("# ///\n")[0]
        settings = tomllib.loads("\n".join(line.removeprefix("#").strip() for line in header.splitlines()))
        # A new release of a package must not change a check that a user already runs.
        assert all("==" in name for name in settings["dependencies"]), script.name
        declared = {name.partition("==")[0] for name in settings["dependencies"]}
        imported = set()
        for node in ast.walk(ast.parse(source)):
            if isinstance(node, ast.Import):
                imported |= {alias.name.partition(".")[0] for alias in node.names}
            elif isinstance(node, ast.ImportFrom) and node.module:
                imported.add(node.module.partition(".")[0])
        needed = {PACKAGES.get(name, name) for name in imported - sys.stdlib_module_names - {"skills"}}
        assert needed <= declared, script.name


def test_the_session_state_check_says_what_it_needs_without_its_package(tmp_path: Path) -> None:
    script = ROOT / "skills/context-engineer/scripts/verify_session_state.py"
    (tmp_path / "yaml.py").write_text("raise ImportError('synthetic')\n", encoding="utf-8")
    result = subprocess.run(
        [sys.executable, str(script), "--state-dir", str(tmp_path)],
        env=os.environ | {"PYTHONPATH": str(tmp_path)},
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=False,
    )
    assert result.returncode == 1
    assert "pyyaml==" in result.stderr
    assert "did not run" in result.stderr
    assert "Traceback" not in result.stderr
