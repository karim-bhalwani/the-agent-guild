import os
import re
import shutil
import subprocess
from pathlib import Path

import pytest


ROOT = Path(__file__).resolve().parents[1]


def test_bundled_customizations_do_not_hardcode_default_skill_paths() -> None:
    hardcoded: list[str] = []
    for folder in ("agents", "instructions", "skills", "templates"):
        for path in (ROOT / folder).rglob("*"):
            if path.is_file() and path.suffix in {".md", ".py"}:
                for number, line in enumerate(path.read_text(encoding="utf-8-sig").splitlines(), 1):
                    if re.search(r"~/\.copilot/skills/", line):
                        hardcoded.append(f"{path.relative_to(ROOT)}:{number}")

    assert not hardcoded, "\n".join(hardcoded)


@pytest.mark.parametrize("custom_home", [True, False])
def test_architect_command_uses_custom_or_default_profile(tmp_path: Path, custom_home: bool) -> None:
    pwsh = shutil.which("pwsh")
    if pwsh is None and os.name != "nt" and not os.environ.get("CI"):
        pytest.skip("pwsh is not installed on this non-Windows machine")
    assert pwsh is not None
    profile = tmp_path / ("custom profile" if custom_home else ".copilot")
    scripts = profile / "skills" / "architect" / "scripts"
    scripts.mkdir(parents=True)
    shutil.copy2(ROOT / "skills" / "architect" / "scripts" / "verify_spec.py", scripts)
    for shared in ("schema_versions.py", "verification_result.py"):
        shutil.copy2(ROOT / "skills" / shared, profile / "skills")
    specs = tmp_path / "specs"
    specs.mkdir()
    (specs / "SPEC.md").write_text(
        "---\nspec_schema_version: 1\n---\n# Specification\n"
        + ("Specification detail.\n" * 50)
        + "\n## Acceptance Criteria\n"
        + "| AC-001 | An input exists | It is checked | The result is valid | unit | Fixture result |\n",
        encoding="utf-8",
    )
    document = (ROOT / "agents" / "architect.agent.md").read_text(encoding="utf-8")
    command = next(
        line
        for line in document.splitlines()
        if line.startswith("uv run ") and "architect/scripts/verify_spec.py" in line
    )
    # PowerShell derives $HOME from USERPROFILE on Windows and HOME elsewhere.
    env = {**os.environ, "HOME": str(tmp_path), "USERPROFILE": str(tmp_path)}
    if custom_home:
        env["COPILOT_HOME"] = str(profile)
    else:
        env.pop("COPILOT_HOME", None)

    quoted_specs = str(specs).replace("'", "''")
    result = subprocess.run(
        [pwsh, "-NoProfile", "-Command", f"{command} --specs-dir '{quoted_specs}'; exit $LASTEXITCODE"],
        cwd=ROOT,
        env=env,
        capture_output=True,
        text=True,
    )

    assert result.returncode == 0, result.stderr + result.stdout
    assert "PASSED" in result.stdout
