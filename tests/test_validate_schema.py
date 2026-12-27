import json
import os
import subprocess
import sys
from pathlib import Path


SCRIPT = Path(__file__).resolve().parents[1] / "skills" / "data-engineering" / "scripts" / "validate_schema.py"


def test_spark_schema_reports_type_mismatch(tmp_path: Path) -> None:
    actual = tmp_path / "actual.json"
    expected = tmp_path / "expected.json"
    actual.write_text(
        json.dumps({"type": "struct", "fields": [{"name": "amount", "type": "string", "nullable": True}]}),
        encoding="utf-8",
    )
    expected.write_text(
        json.dumps({"type": "struct", "fields": [{"name": "amount", "type": "integer", "nullable": True}]}),
        encoding="utf-8",
    )

    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--actual", str(actual), "--expected", str(expected)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        env={**os.environ, "PYTHONUTF8": "1"},
    )

    assert result.returncode == 1
    assert "TYPE_MISMATCH" in result.stdout
    assert "string" in result.stdout
    assert "integer" in result.stdout


def test_missing_type_is_an_input_error(tmp_path: Path) -> None:
    actual = tmp_path / "actual.json"
    expected = tmp_path / "expected.json"
    actual.write_text('[{"name": "amount"}]', encoding="utf-8")
    expected.write_text('[{"name": "amount"}]', encoding="utf-8")

    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--actual", str(actual), "--expected", str(expected)],
        capture_output=True,
        text=True,
    )

    assert result.returncode == 2
    assert "must have a non-empty type" in result.stderr


def test_spark_and_legacy_field_types_are_compatible(tmp_path: Path) -> None:
    actual = tmp_path / "actual.json"
    expected = tmp_path / "expected.json"
    actual.write_text('[{"name": "amount", "type": "integer"}]', encoding="utf-8")
    expected.write_text('[{"name": "amount", "dataType": "INTEGER"}]', encoding="utf-8")

    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--actual", str(actual), "--expected", str(expected)],
        capture_output=True,
        text=True,
        encoding="utf-8",
        env={**os.environ, "PYTHONUTF8": "1"},
    )

    assert result.returncode == 0
    assert "Schema is valid" in result.stdout
