import asyncio
import json
import os
import subprocess
import sys
from pathlib import Path

import pytest
import tag_data_privacy.__main__ as entrypoint
from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client


REPOSITORY_ROOT = Path(__file__).parents[3]
PACKAGE_DIRECTORY = REPOSITORY_ROOT / "mcp" / "tag-data-privacy"


@pytest.mark.parametrize(
    ("case", "config", "expected_status", "expected_stdout"),
    [
        (
            "deduplicated",
            {
                "version": 1,
                "data_sources": {
                    "one": {"engine": "sqlite", "path_env": "TEST_Z_PATH"},
                    "two": {"engine": "sqlserver", "connection_string_env": "TEST_Z_PATH"},
                    "three": {"engine": "sqlite", "path_env": "TEST_A_PATH"},
                },
            },
            0,
            "TEST_A_PATH\nTEST_Z_PATH\n",
        ),
        ("empty", {"version": 1, "data_sources": {}}, 0, ""),
        ("invalid-json", "{", 2, ""),
        ("invalid-pattern", {"version": 1, "data_sources": {}, "blocked_column_patterns": ["(?<x>a)"]}, 2, ""),
        ("unset", None, 2, ""),
        ("missing", "missing", 2, ""),
    ],
)
def test_ac_mcp_11_env_names_subprocess(case, config, expected_status, expected_stdout, tmp_path, monkeypatch):
    config_path = tmp_path / "config.json"
    if case == "unset":
        monkeypatch.delenv("TAG_DP_CONFIG", raising=False)
    else:
        monkeypatch.setenv("TAG_DP_CONFIG", str(config_path))
        if case != "missing":
            config_path.write_text(config if isinstance(config, str) else json.dumps(config), encoding="utf-8")
    monkeypatch.setenv("TEST_Z_PATH", "fake-secret-for-env-name-test")

    result = subprocess.run(
        [sys.executable, "-m", "tag_data_privacy", "--env-names"],
        input="",
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )

    assert result.returncode == expected_status
    assert result.stdout == expected_stdout
    assert result.stderr == ""
    assert "fake-secret-for-env-name-test" not in result.stdout + result.stderr


def test_ac_mcp_11_rejects_other_command_line_arguments(tmp_path, monkeypatch):
    monkeypatch.setenv("TAG_DP_CONFIG", str(tmp_path / "missing.json"))
    result = subprocess.run(
        [sys.executable, "-m", "tag_data_privacy", "--unknown"],
        input="",
        capture_output=True,
        text=True,
        timeout=30,
        check=False,
    )
    assert result.returncode == 2
    assert result.stdout == result.stderr == ""


def write_config(path: Path) -> Path:
    path.write_text(
        json.dumps(
            {
                "version": 1,
                "data_sources": {"local": {"engine": "sqlite", "path_env": "TAG_DP_LOCAL_SQLITE"}},
            }
        ),
        encoding="utf-8",
    )
    return path


def test_ac_mcp_10_stdio_client_lists_tools_and_reads_server_version(sqlite_database, tmp_path):
    config_path = write_config(tmp_path / "config.json")
    environment = os.environ.copy()
    environment["TAG_DP_CONFIG"] = str(config_path.resolve())
    environment["TAG_DP_LOCAL_SQLITE"] = str(sqlite_database.resolve())
    parameters = StdioServerParameters(
        command="uv",
        args=[
            "run",
            "--project",
            str(PACKAGE_DIRECTORY.resolve()),
            "--locked",
            "tag-data-privacy",
        ],
        env=environment,
        cwd=str(REPOSITORY_ROOT.resolve()),
    )

    async def exercise_client():
        async with stdio_client(parameters) as (read_stream, write_stream):
            async with ClientSession(read_stream, write_stream) as session:
                initialized = await session.initialize()
                tools = await session.list_tools()
                sources = await session.call_tool("list_sources", {})
                return initialized, tools, sources

    async def bounded_client():
        async with asyncio.timeout(30):
            return await exercise_client()

    initialized, tools, sources = asyncio.run(bounded_client())

    assert initialized.server_info.name == "tag-data-privacy"
    assert initialized.server_info.version == "0.1.0"
    assert [tool.name for tool in tools.tools] == [
        "list_sources",
        "list_tables",
        "describe_table",
        "list_relationships",
        "check_query",
        "list_extracts",
        "read_extract",
        "create_synthetic",
        "query_synthetic",
    ]
    assert len(sources.content) == 1
    assert json.loads(sources.content[0].text)["sources"] == [{"name": "local", "engine": "sqlite"}]


def test_stdio_server_starts_without_config_and_denies_calls():
    environment = os.environ.copy()
    environment.pop("TAG_DP_CONFIG", None)
    parameters = StdioServerParameters(
        command="uv",
        args=[
            "run",
            "--project",
            str(PACKAGE_DIRECTORY.resolve()),
            "--locked",
            "tag-data-privacy",
        ],
        env=environment,
        cwd=str(REPOSITORY_ROOT.resolve()),
    )

    async def exercise_client():
        async with stdio_client(parameters) as (read_stream, write_stream):
            async with ClientSession(read_stream, write_stream) as session:
                await session.initialize()
                return await session.call_tool("list_sources", {})

    async def bounded_client():
        async with asyncio.timeout(30):
            return await exercise_client()

    result = asyncio.run(bounded_client())

    assert result.is_error is True
    assert result.content[0].text == "denied: config_unavailable"


def test_invalid_config_path_still_starts_server(monkeypatch):
    seen = []

    def fail_resolve(_path):
        raise OSError("private path")

    class FakeServer:
        def run(self, transport):
            seen.append(transport)

    def capture_service(service):
        seen.append(service.config)
        return FakeServer()

    monkeypatch.setenv("TAG_DP_CONFIG", "missing-config.json")
    monkeypatch.setattr(Path, "resolve", fail_resolve)
    monkeypatch.setattr(entrypoint, "build_server", capture_service)

    entrypoint.main([])

    assert seen == [None, "stdio"]
