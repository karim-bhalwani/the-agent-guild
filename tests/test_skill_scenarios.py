"""Offline contract checks for skill behavior scenarios."""

from __future__ import annotations

import json
import os
import socket
import subprocess
from collections import defaultdict
from pathlib import Path

import pytest
from jsonschema import Draft202012Validator

FIXTURES = Path(__file__).parent / "fixtures"
SCENARIOS = FIXTURES / "skill-scenarios.json"
HELD_OUT = FIXTURES / "skill-scenarios-heldout.json"
SCHEMA = FIXTURES / "skill-scenarios.schema.json"


def _validate(payload: object, schema: dict[str, object]) -> list[str]:
    errors = [
        f"{'.'.join(str(part) for part in error.absolute_path) or '<root>'}: {error.message}"
        for error in Draft202012Validator(schema).iter_errors(payload)
    ]
    if not errors and isinstance(payload, dict):
        locations: dict[str, list[str]] = defaultdict(list)
        for index, item in enumerate(payload["scenarios"]):
            locations[item["id"]].append(f"scenarios.{index}")
        errors.extend(
            f"duplicate scenario id: {name} ({', '.join(paths)})" for name, paths in locations.items() if len(paths) > 1
        )
    return errors


def _load() -> tuple[object, dict[str, object]]:
    payload = json.loads(SCENARIOS.read_text(encoding="utf-8"))
    schema = json.loads(SCHEMA.read_text(encoding="utf-8"))
    return payload, schema


def test_ac_001_scenarios_match_schema_and_have_unique_ids() -> None:
    payload, schema = _load()
    Draft202012Validator.check_schema(schema)
    assert _validate(payload, schema) == []


def test_ac_005_held_out_scenarios_are_valid_and_disjoint() -> None:
    payload, schema = _load()
    assert HELD_OUT.is_file(), "held-out scenario file is missing"
    held_out = json.loads(HELD_OUT.read_text(encoding="utf-8"))
    assert _validate(held_out, schema) == []
    assert isinstance(payload, dict)
    assert isinstance(held_out, dict)
    combined = {"schema_version": 1, "scenarios": payload["scenarios"] + held_out["scenarios"]}
    assert _validate(combined, schema) == []
    development_prompts = {scenario["prompt"] for scenario in payload["scenarios"]}
    held_out_prompts = {scenario["prompt"] for scenario in held_out["scenarios"]}
    assert development_prompts.isdisjoint(held_out_prompts)


def test_ac_002_missing_prompt_reports_error() -> None:
    payload, schema = _load()
    assert isinstance(payload, dict)
    del payload["scenarios"][0]["prompt"]
    assert any("scenarios.0" in error and "prompt" in error for error in _validate(payload, schema))


def test_ac_002_unexpected_field_reports_location() -> None:
    payload, schema = _load()
    assert isinstance(payload, dict)
    payload["scenarios"][0]["unexpected"] = True
    assert any("scenarios.0" in error and "unexpected" in error for error in _validate(payload, schema))


def test_ac_002_empty_scenarios_are_rejected() -> None:
    payload, schema = _load()
    assert isinstance(payload, dict)
    payload["scenarios"] = []
    assert any("scenarios" in error for error in _validate(payload, schema))


def test_ac_002_duplicate_ids_report_error() -> None:
    payload, schema = _load()
    assert isinstance(payload, dict)
    payload["scenarios"][1]["id"] = payload["scenarios"][0]["id"]
    assert any(
        "duplicate scenario id" in error and "scenarios.0" in error and "scenarios.1" in error
        for error in _validate(payload, schema)
    )


def test_ac_004_fixture_validation_stays_offline(monkeypatch: pytest.MonkeyPatch) -> None:
    def reject_external_access(*args: object, **kwargs: object) -> None:
        raise AssertionError("offline scenario validation attempted external access")

    monkeypatch.setattr(socket, "socket", reject_external_access)
    monkeypatch.setattr(subprocess, "Popen", reject_external_access)
    monkeypatch.setattr(os, "system", reject_external_access)
    payload, schema = _load()
    assert _validate(payload, schema) == []
    held_out = json.loads(HELD_OUT.read_text(encoding="utf-8"))
    assert _validate(held_out, schema) == []
