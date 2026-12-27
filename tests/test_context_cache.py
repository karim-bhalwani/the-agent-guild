import subprocess
import sys
from pathlib import Path

import pytest

SCRIPT = Path(__file__).resolve().parents[1] / "skills" / "context-engineer" / "scripts" / "context_cache.py"


@pytest.mark.parametrize("command", ["add", "clear"])
def test_cache_mutations_are_disabled_without_changing_state(tmp_path: Path, command: str) -> None:
    state = tmp_path / "SESSION_STATE.md"
    original = "# State\n\n## Context Cache\n\n- Existing entry\n"
    state.write_text(original, encoding="utf-8")
    args = [sys.executable, str(SCRIPT), "--state-path", str(state), command]
    if command == "add":
        args += ["--path", "example.py", "--summary", "example"]

    result = subprocess.run(args, capture_output=True, text=True, encoding="utf-8", check=False)

    assert result.returncode != 0
    assert "disabled" in result.stderr.lower()
    assert state.read_text(encoding="utf-8") == original


@pytest.mark.parametrize("command, expected_code, expected_message", [("query", 1, "MISS"), ("list", 0, "empty")])
def test_cache_read_operations_remain_available(
    tmp_path: Path, command: str, expected_code: int, expected_message: str
) -> None:
    state = tmp_path / "SESSION_STATE.md"
    state.write_text("# State\n\n## Context Cache\n\n", encoding="utf-8")
    args = [sys.executable, str(SCRIPT), "--state-path", str(state), command]
    if command == "query":
        args += ["--path", "example.py"]

    result = subprocess.run(args, capture_output=True, text=True, encoding="utf-8", check=False)

    assert result.returncode == expected_code
    assert expected_message in result.stdout
