import subprocess
import sys
from pathlib import Path


SCRIPT = Path(__file__).resolve().parents[1] / "update_versions.py"


def test_updates_release_marker_and_customization(tmp_path: Path) -> None:
    marker = tmp_path / ".the-agent-guild-version"
    marker.write_text("version=13.0\nupdated=04-December-2026\n", encoding="utf-8")
    skill = tmp_path / "skills" / "example" / "SKILL.md"
    skill.parent.mkdir(parents=True)
    skill.write_text(
        '---\nname: example\nmetadata:\n  version: "13.0"\n  updated: "04-December-2026"\n---\n\n# Example\n',
        encoding="utf-8",
    )

    subprocess.run(
        [sys.executable, str(SCRIPT), "--root", str(tmp_path), "--version", "2.0", "--date", "11-December-2026"],
        check=True,
        capture_output=True,
        text=True,
    )

    assert marker.read_text(encoding="utf-8") == "version=2.0\nupdated=11-December-2026\n"
    assert skill.read_text(encoding="utf-8") == (
        '---\nname: example\nmetadata:\n  version: "2.0"\n  updated: "11-December-2026"\n---\n\n# Example\n'
    )


def test_dry_run_does_not_change_release_marker(tmp_path: Path) -> None:
    marker = tmp_path / ".the-agent-guild-version"
    original = "version=13.0\nupdated=04-December-2026\n"
    marker.write_text(original, encoding="utf-8")

    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--root",
            str(tmp_path),
            "--version",
            "2.0",
            "--date",
            "11-December-2026",
            "--dry-run",
        ],
        check=True,
        capture_output=True,
        text=True,
    )

    assert marker.read_text(encoding="utf-8") == original
    assert ".the-agent-guild-version" in result.stdout


def test_defaults_follow_existing_release_marker(tmp_path: Path) -> None:
    (tmp_path / ".the-agent-guild-version").write_text("version=2.1\nupdated=12-December-2026\n", encoding="utf-8")
    skill = tmp_path / "skills" / "example" / "SKILL.md"
    skill.parent.mkdir(parents=True)
    skill.write_text('---\nversion: "2.0"\nupdated: "11-December-2026"\n---\n\n# Example\n', encoding="utf-8")

    subprocess.run(
        [sys.executable, str(SCRIPT), "--root", str(tmp_path)],
        check=True,
        capture_output=True,
        text=True,
    )

    assert (tmp_path / ".the-agent-guild-version").read_text(encoding="utf-8") == (
        "version=2.1\nupdated=12-December-2026\n"
    )
    assert 'version: "2.1"' in skill.read_text(encoding="utf-8")


def test_invalid_release_marker_fails_before_updating_customizations(tmp_path: Path) -> None:
    (tmp_path / ".the-agent-guild-version").write_text("version=13.0\n", encoding="utf-8")
    skill = tmp_path / "skills" / "example" / "SKILL.md"
    skill.parent.mkdir(parents=True)
    original = '---\nversion: "13.0"\n---\n\n# Example\n'
    skill.write_text(original, encoding="utf-8")

    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--root", str(tmp_path), "--version", "2.0", "--date", "11-December-2026"],
        capture_output=True,
        text=True,
    )

    assert result.returncode != 0
    assert "updated" in result.stderr
    assert skill.read_text(encoding="utf-8") == original


def test_ac_401_updates_customizations_from_the_tag_release_marker(tmp_path: Path) -> None:
    marker = tmp_path / ".the-agent-guild-version"
    marker.write_text("version=1.9\nupdated=14-December-2026\n", encoding="utf-8")
    skill = tmp_path / "skills" / "example" / "SKILL.md"
    skill.parent.mkdir(parents=True)
    skill.write_text(
        '---\nname: example\nmetadata:\n  version: "1.9"\n  updated: "14-December-2026"\n---\n\n# Example\n',
        encoding="utf-8",
    )

    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--root",
            str(tmp_path),
            "--version",
            "2.0",
            "--date",
            "15-December-2026",
        ],
        capture_output=True,
        text=True,
    )

    assert result.returncode == 0, result.stderr
    assert marker.read_text(encoding="utf-8") == "version=2.0\nupdated=15-December-2026\n"
    assert 'version: "2.0"' in skill.read_text(encoding="utf-8")
    assert 'updated: "15-December-2026"' in skill.read_text(encoding="utf-8")
