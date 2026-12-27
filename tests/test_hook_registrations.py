"""Tests for the hook registration generator."""

import json
import shutil
from pathlib import Path

import pytest

from ci import generate_hook_registrations as generator

ROOT = Path(__file__).resolve().parents[1]


def test_committed_registrations_match_the_generator() -> None:
    assert generator.stale_files(ROOT) == []


def test_every_registered_script_exists() -> None:
    for hooks in generator.REGISTRATIONS.values():
        for hook in hooks:
            assert (ROOT / "hooks" / hook.category / f"{hook.script}.ps1").is_file()


def test_changed_and_unknown_files_are_reported(tmp_path: Path) -> None:
    shutil.copytree(ROOT / "hooks", tmp_path / "hooks")
    core = tmp_path / "hooks" / "the-agent-guild-core.json"
    core.write_text(core.read_text(encoding="utf-8").replace('"timeoutSec": 5', '"timeoutSec": 9', 1), encoding="utf-8")
    (tmp_path / "hooks" / "extra.json").write_text("{}", encoding="utf-8")
    # VS Code loads subfolders too, so a .json file there is an active registration.
    (tmp_path / "hooks" / "the-agent-guild-observe" / "nested.json").write_text("{}", encoding="utf-8")
    assert generator.stale_files(tmp_path) == [
        "the-agent-guild-core.json",
        "extra.json",
        "the-agent-guild-observe/nested.json",
    ]


@pytest.mark.parametrize("name", sorted(generator.REGISTRATIONS))
def test_registrations_are_version_one(name: str) -> None:
    document = json.loads(generator.render(generator.REGISTRATIONS[name]))
    assert document["version"] == 1
    assert all(entry["type"] == "command" for entries in document["hooks"].values() for entry in entries)
