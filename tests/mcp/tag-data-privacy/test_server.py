import asyncio
import json
import re

from tag_data_privacy.audit import StderrAuditSink
from tag_data_privacy.domain.config import Config, DataSourceConfig, ExtractsConfig, MetadataConfig, SyntheticConfig
from tag_data_privacy.service import Service
from tag_data_privacy.server import build_server
from mcp.types import CallToolResult


def fixture_config():
    return Config(
        version=1,
        data_sources={"local": DataSourceConfig("sqlite", path_env="TAG_DP_LOCAL_SQLITE")},
        metadata=MetadataConfig(),
        extracts=ExtractsConfig(),
        synthetic=SyntheticConfig(),
        blocked_column_names=(),
        blocked_column_words=(),
        max_calls_per_process=100,
    )


def result_text(result):
    assert len(result.content) == 1
    assert result.content[0].type == "text"
    return result.content[0].text


def test_ac_mcp_2_server_exposes_nine_tools_with_descriptions():
    server = build_server(Service(fixture_config(), StderrAuditSink()))

    tools = asyncio.run(server.list_tools())

    assert [tool.name for tool in tools] == [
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
    assert all(
        tool.description is not None and tool.description.startswith("Metadata only; never returns table rows.")
        for tool in tools[:5]
    )
    assert all(
        tool.description is not None
        and tool.description.startswith(
            "Works only on CSV extracts; rows are returned only if the whole file passes the personal-data check."
        )
        for tool in tools[5:7]
    )
    assert all(
        tool.description is not None
        and tool.description.startswith(
            "Fake data in SQLite dialect. Use it to test query logic; T-SQL-only syntax may need adjusting."
        )
        for tool in tools[7:]
    )


def test_server_returns_json_for_success_and_exact_denial_text(sqlite_database):
    service = Service(fixture_config(), StderrAuditSink())
    server = build_server(service)

    success = call_tool(server, "list_sources", {})
    denied = call_tool(server, "describe_table", {"source": "local", "table": "missing"})

    assert success.is_error is False
    assert json.loads(result_text(success)) == {
        "server": "tag-data-privacy",
        "version": "0.1.0",
        "sources": [{"name": "local", "engine": "sqlite"}],
        "calls_left": 99,
    }
    assert success.structured_content == json.loads(result_text(success))
    assert denied.structured_content is None
    assert denied.is_error is True
    assert result_text(denied) == "denied: unknown_table"


def test_server_converts_unexpected_exception_to_internal_error_without_logging(capfd):
    service = Service(fixture_config(), StderrAuditSink())

    def explode():
        raise RuntimeError("private driver message")

    service.list_sources = explode
    server = build_server(service)
    result = call_tool(server, "list_sources", {})

    assert result.is_error is True
    assert result_text(result) == "denied: internal_error"
    assert "private driver message" not in capfd.readouterr().err


def test_server_without_config_returns_config_unavailable_for_every_tool(capfd):
    server = build_server(Service(None, StderrAuditSink()))
    calls = [
        ("list_sources", {}),
        ("list_tables", {"source": "local"}),
        ("describe_table", {"source": "local", "table": "customers"}),
        ("list_relationships", {"source": "local", "table": "customers"}),
        ("check_query", {"source": "local", "sql": "SELECT 1"}),
        ("list_extracts", {}),
        ("read_extract", {"name": "sample.csv"}),
        ("create_synthetic", {"source": "local", "tables": ["customers"]}),
        ("query_synthetic", {"source": "local", "sql": "SELECT 1"}),
    ]

    results = [call_tool(server, name, arguments) for name, arguments in calls]

    assert all(result.is_error for result in results)
    assert [result_text(result) for result in results] == [
        "denied: config_unavailable",
    ] * 9
    assert capfd.readouterr().out == ""


def test_ac_mcp_6_all_metadata_and_materialized_query_responses_hide_canary(sqlite_database, capfd):
    server = build_server(Service(fixture_config(), StderrAuditSink()))
    materialized_json_query = (
        "WITH x AS MATERIALIZED (SELECT json_extract('{}', email) AS q FROM customers) SELECT * FROM x a, x b"
    )
    calls = [
        ("list_sources", {}),
        ("list_tables", {"source": "local"}),
        ("describe_table", {"source": "local", "table": "customers"}),
        ("list_relationships", {"source": "local", "table": "orders"}),
        ("check_query", {"source": "local", "sql": materialized_json_query}),
    ]

    results = [call_tool(server, name, arguments) for name, arguments in calls]
    captured = capfd.readouterr()

    assert all("CANARY" not in result_text(result) for result in results)
    assert "CANARY" not in captured.out
    assert "CANARY" not in captured.err


def call_tool(server, name, arguments) -> CallToolResult:
    result = asyncio.run(server.call_tool(name, arguments))
    assert isinstance(result, CallToolResult)
    return result


def test_tools_say_whether_they_write_and_describe_every_parameter():
    server = build_server(Service(fixture_config(), StderrAuditSink()))
    tools = {tool.name: tool for tool in asyncio.run(server.list_tools())}

    annotations = {name: tool.annotations for name, tool in tools.items() if tool.annotations is not None}
    assert annotations.keys() == tools.keys()
    writers = [name for name, hints in annotations.items() if hints.read_only_hint is not True]
    assert writers == ["create_synthetic"]
    assert all(hints.open_world_hint is False for hints in annotations.values())
    assert annotations["create_synthetic"].destructive_hint is False
    for tool in tools.values():
        for name, schema in tool.input_schema["properties"].items():
            assert schema.get("description"), f"{tool.name}.{name} has no description"


def test_parameter_limits_in_the_schema_follow_the_configuration():
    config = fixture_config()
    server = build_server(Service(config, StderrAuditSink()))
    schemas = {tool.name: tool.input_schema["properties"] for tool in asyncio.run(server.list_tools())}

    assert schemas["read_extract"]["limit"]["maximum"] == config.extracts.max_rows_returned
    assert schemas["create_synthetic"]["rows_per_table"]["maximum"] == config.synthetic.max_rows_per_table
    assert schemas["create_synthetic"]["tables"]["maxItems"] == config.synthetic.max_tables
    assert schemas["query_synthetic"]["limit"]["maximum"] == 1000


def test_a_value_over_a_schema_limit_still_reaches_the_audited_check(sqlite_database, capfd):
    server = build_server(Service(fixture_config(), StderrAuditSink()))

    result = call_tool(server, "create_synthetic", {"source": "local", "tables": ["customers"], "rows_per_table": 5000})

    assert result_text(result).startswith("denied: input_invalid")
    assert '"reason":"input_invalid"' in capfd.readouterr().err


def test_instructions_are_short_and_name_only_real_tools():
    server = build_server(Service(fixture_config(), StderrAuditSink()))
    names = {tool.name for tool in asyncio.run(server.list_tools())}

    assert server.instructions is not None
    assert len(server.instructions) < 800
    assert set(re.findall(r"\b[a-z]+_[a-z]+\b", server.instructions)) <= names
