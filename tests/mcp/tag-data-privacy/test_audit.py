import json
import os
from datetime import UTC, datetime
from pathlib import Path

import pytest

import tag_data_privacy.__main__ as entrypoint
from tag_data_privacy.audit import CombinedAuditSink, ObserveAuditSink


@pytest.fixture(autouse=True)
def _observe_on(monkeypatch):
    monkeypatch.delenv("TAG_OBSERVE", raising=False)


@pytest.fixture
def folder(tmp_path) -> Path:
    path = tmp_path / "tag" / "observe"
    path.mkdir(parents=True)
    return path


def write_one(profile: Path) -> None:
    ObserveAuditSink(profile).write(tool="check_query", decision="deny", reason="unknown_source", source="payroll")


def today_file(folder: Path) -> Path:
    return folder / f"mcp-{datetime.now(UTC):%Y%m%d}.jsonl"


def test_observe_sink_writes_one_line_without_the_source_name(tmp_path, folder):
    write_one(tmp_path)

    lines = today_file(folder).read_text(encoding="utf-8").splitlines()
    assert len(lines) == 1
    record = json.loads(lines[0])
    assert list(record) == ["v", "ts", "tool", "decision", "reason"]
    assert record["tool"] == "check_query"
    assert record["decision"] == "deny"
    assert record["reason"] == "unknown_source"
    assert "payroll" not in lines[0]


def test_observe_sink_follows_the_observe_switches(tmp_path, folder, monkeypatch):
    monkeypatch.setenv("TAG_OBSERVE", "off")
    write_one(tmp_path)
    monkeypatch.delenv("TAG_OBSERVE")
    (folder / "disabled").write_text("", encoding="utf-8")
    write_one(tmp_path)

    assert not today_file(folder).exists()


def test_observe_sink_creates_no_folder(tmp_path):
    write_one(tmp_path)

    assert list(tmp_path.iterdir()) == []


def test_observe_sink_stops_at_the_daily_size_limit(tmp_path, folder):
    path = today_file(folder)
    with path.open("wb") as stream:
        stream.truncate(5 * 1024 * 1024)

    write_one(tmp_path)

    assert path.stat().st_size == 5 * 1024 * 1024


@pytest.mark.skipif(os.name == "nt", reason="symbolic links need extra rights on Windows")
def test_observe_sink_does_not_follow_a_link(tmp_path, folder):
    target = tmp_path / "elsewhere.txt"
    target.write_text("", encoding="utf-8")
    today_file(folder).symlink_to(target)

    write_one(tmp_path)

    assert target.read_text(encoding="utf-8") == ""


def test_observe_sink_never_raises(tmp_path, folder):
    today_file(folder).mkdir()

    write_one(tmp_path)


def test_combined_sink_writes_to_every_sink():
    calls = []

    class Recorder:
        def write(self, **record):
            calls.append(record)

    CombinedAuditSink([Recorder(), Recorder()]).write(tool="t", decision="allow", reason="ok", source=None)

    assert calls == [{"tool": "t", "decision": "allow", "reason": "ok", "source": None}] * 2


@pytest.mark.parametrize(("config_folder", "written"), [("tag-data-privacy", True), ("elsewhere", False)])
def test_server_adds_the_observe_sink_only_for_an_installed_configuration(
    tmp_path, folder, monkeypatch, config_folder, written
):
    config_dir = tmp_path / config_folder
    config_dir.mkdir()
    config_path = config_dir / "config.json"
    config_path.write_text('{"version": 1, "data_sources": {}}', encoding="utf-8")
    monkeypatch.setenv("TAG_DP_CONFIG", str(config_path))

    class FakeServer:
        def run(self, _transport):
            return None

    services = []

    def fake_build(service):
        services.append(service)
        return FakeServer()

    monkeypatch.setattr(entrypoint, "build_server", fake_build)

    assert entrypoint.main([]) == 0
    services[0].list_sources()

    assert today_file(folder).exists() is written
