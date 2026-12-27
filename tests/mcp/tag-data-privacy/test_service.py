import json
import threading
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime

import pytest

from tag_data_privacy.audit import StderrAuditSink
from tag_data_privacy.domain.config import Config, DataSourceConfig, ExtractsConfig, MetadataConfig, SyntheticConfig
from tag_data_privacy.domain.errors import Denied, ReasonCode
from tag_data_privacy.domain.models import Column, ForeignKey, Index, QueryCheck, Table, TableDetail
from tag_data_privacy.service import Service


class RecordingAudit:
    def __init__(self):
        self.calls = []
        self.lock = threading.Lock()

    def write(self, *, tool, decision, reason, source):
        with self.lock:
            self.calls.append({"tool": tool, "decision": decision, "reason": reason, "source": source})


class FakeAdapter:
    def __init__(self, *, tables=None, failure=None):
        self.tables = tables if tables is not None else []
        self.failure = failure

    def _raise_if_needed(self):
        if self.failure is not None:
            raise self.failure

    def list_tables(self, schema=None):
        self._raise_if_needed()
        return self.tables

    def login_can_write(self):
        return False

    def describe_table(self, table):
        self._raise_if_needed()
        return TableDetail(
            "dbo",
            "orders",
            "table",
            (Column("order_id", "int", False, max_length=4),),
            ("order_id",),
            (Index("IX_orders", ("order_id",), True),),
        )

    def list_relationships(self, table):
        self._raise_if_needed()
        return [
            ForeignKey(
                "FK_orders_customer",
                "dbo.orders",
                ("customer_id",),
                "dbo.customers",
                ("id",),
                "outgoing",
            )
        ]

    def check_query(self, sql):
        self._raise_if_needed()
        return QueryCheck(True, (Column("order_id", "int", False),))


def make_config(*, row_counts="rounded", budget=500):
    return Config(
        version=1,
        data_sources={"local": DataSourceConfig("sqlite", path_env="DB_PATH")},
        metadata=MetadataConfig(row_counts=row_counts),
        extracts=ExtractsConfig(),
        synthetic=SyntheticConfig(),
        blocked_column_names=(),
        blocked_column_words=(),
        max_calls_per_process=budget,
    )


def make_service(config=None, *, adapter=None):
    audit = RecordingAudit()
    factory_calls = []

    def factory(source):
        factory_calls.append(source)
        if adapter is None:
            return FakeAdapter()
        return adapter

    return Service(config, audit, adapter_factory=factory), audit, factory_calls


def assert_denied(call, code):
    with pytest.raises(Denied) as error:
        call()
    assert error.value.code is code
    return error.value


def test_service_denial_order_is_budget_config_input_then_source():
    service, _, _ = make_service(make_config(budget=0))
    assert_denied(lambda: service.describe_table("missing", "x" * 201), ReasonCode.BUDGET_EXCEEDED)

    service, _, _ = make_service(None)
    assert_denied(lambda: service.describe_table("missing", "x" * 201), ReasonCode.CONFIG_UNAVAILABLE)

    service, _, factory_calls = make_service(make_config())
    assert_denied(lambda: service.describe_table("missing", "x" * 201), ReasonCode.INPUT_TOO_LARGE)
    assert factory_calls == []

    service, _, factory_calls = make_service(make_config())
    assert_denied(lambda: service.describe_table("missing", "orders"), ReasonCode.UNKNOWN_SOURCE)
    assert factory_calls == []


def test_service_checks_string_list_and_utf8_json_input_limits_before_adapter():
    service, _, factory_calls = make_service(make_config())
    assert_denied(
        lambda: service.describe_table("local", ["column"] * 51),
        ReasonCode.INPUT_TOO_LARGE,
    )
    assert_denied(
        lambda: service.check_query("local", "é" * 13_000),
        ReasonCode.INPUT_TOO_LARGE,
    )
    assert_denied(
        lambda: service.check_query("local", "x" * 20_001),
        ReasonCode.INPUT_TOO_LARGE,
    )
    assert factory_calls == []


def test_service_counts_calls_atomically_across_threads():
    service, audit, _ = make_service(make_config(budget=3))

    def call():
        try:
            service.list_sources()
            return "allowed"
        except Denied as error:
            return error.code.value

    with ThreadPoolExecutor(max_workers=12) as executor:
        outcomes = list(executor.map(lambda _: call(), range(12)))

    assert outcomes.count("allowed") == 3
    assert outcomes.count("budget_exceeded") == 9
    assert len(audit.calls) == 12


def test_service_returns_exact_shapes_and_rounds_row_counts():
    adapter = FakeAdapter(
        tables=[
            Table("sales", "orders", "table", 123456),
            Table("sales", "v_orders", "view", None),
        ]
    )
    service, audit, _ = make_service(make_config(), adapter=adapter)

    sources = service.list_sources()
    tables = service.list_tables("local", schema="sales")
    detail = service.describe_table("local", "dbo.orders")
    relationships = service.list_relationships("local", "dbo.orders")
    query = service.check_query("local", "SELECT order_id FROM orders")

    assert sources == {
        "server": "tag-data-privacy",
        "version": "0.1.0",
        "sources": [{"name": "local", "engine": "sqlite"}],
        "calls_left": 499,
    }
    assert tables == {
        "tables": [
            {"schema": "sales", "name": "orders", "kind": "table", "row_count": 120000},
            {"schema": "sales", "name": "v_orders", "kind": "view", "row_count": None},
        ]
    }
    assert detail == {
        "schema": "dbo",
        "name": "orders",
        "kind": "table",
        "columns": [{"name": "order_id", "type": "int", "nullable": False, "is_identity": False, "is_computed": False}],
        "primary_key": ["order_id"],
        "indexes": [{"name": "IX_orders", "columns": ["order_id"], "unique": True}],
    }
    assert relationships == {
        "foreign_keys": [
            {
                "name": "FK_orders_customer",
                "table": "dbo.orders",
                "columns": ["customer_id"],
                "references_table": "dbo.customers",
                "references_columns": ["id"],
                "direction": "outgoing",
            }
        ]
    }
    assert query == {"valid": True, "columns": [{"name": "order_id", "type": "int", "nullable": False}]}
    assert len(audit.calls) == 5
    assert all(call["decision"] == "allow" and call["reason"] == "ok" for call in audit.calls)


def test_service_includes_child_table_in_relationship_results():
    service, _, _ = make_service(make_config())

    result = service.list_relationships("local", "dbo.orders")

    assert result["foreign_keys"][0].get("table") == "dbo.orders"


def test_service_can_hide_row_counts_and_truncates_table_lists():
    many_tables = [Table("dbo", f"table_{index}", "table", 77) for index in range(2_001)]
    adapter = FakeAdapter(tables=many_tables)
    service, _, _ = make_service(make_config(row_counts="none"), adapter=adapter)

    result = service.list_tables("local")

    assert len(result["tables"]) == 2_000
    assert result["tables"][0]["row_count"] is None
    assert result["truncated"] is True
    assert len(result) == 2


def test_service_audits_each_denial_once_without_detail_or_exception_text():
    failure = RuntimeError("sensitive driver detail")
    service, audit, _ = make_service(make_config(), adapter=FakeAdapter(failure=failure))

    denied = assert_denied(lambda: service.list_tables("local"), ReasonCode.INTERNAL_ERROR)
    unknown = assert_denied(lambda: service.list_tables("not-configured"), ReasonCode.UNKNOWN_SOURCE)

    assert "sensitive driver detail" not in repr(denied)
    assert audit.calls == [
        {"tool": "list_tables", "decision": "deny", "reason": "internal_error", "source": "local"},
        {"tool": "list_tables", "decision": "deny", "reason": "unknown_source", "source": None},
    ]
    assert "not-configured" not in repr(unknown)


def test_service_missing_config_denies_every_tool_and_audits_once():
    service, audit, factory_calls = make_service(None)

    assert_denied(lambda: service.list_sources(), ReasonCode.CONFIG_UNAVAILABLE)
    assert_denied(lambda: service.check_query("local", "x" * 20_001), ReasonCode.CONFIG_UNAVAILABLE)

    assert factory_calls == []
    assert len(audit.calls) == 2
    assert all(call["reason"] == "config_unavailable" for call in audit.calls)
    assert all(call["source"] is None for call in audit.calls)


def test_ac_mcp_8_stderr_audit_is_one_json_line_with_safe_reason_and_source(capfd):
    sink = StderrAuditSink()

    sink.write(tool="list_tables", decision="deny", reason="unknown_table", source=None)

    output = capfd.readouterr().err
    record = json.loads(output)
    assert output.endswith("\n")
    assert set(record) == {"ts", "tool", "decision", "reason", "source"}
    assert record["tool"] == "list_tables"
    assert record["decision"] == "deny"
    assert record["reason"] == "unknown_table"
    assert record["source"] == "unknown"
    assert datetime.fromisoformat(record["ts"]).tzinfo == UTC


class WritableAdapter(FakeAdapter):
    def __init__(self, can_write):
        super().__init__()
        self.can_write = can_write
        self.checks = 0

    def login_can_write(self):
        self.checks += 1
        if isinstance(self.can_write, Exception):
            raise self.can_write
        return self.can_write


def test_list_tables_warns_once_checked_when_the_login_can_write():
    adapter = WritableAdapter(True)
    service, _, _ = make_service(make_config(), adapter=adapter)

    first = service.list_tables("local")
    second = service.list_tables("local")

    assert "can change data" in first["warning"]
    assert second["warning"] == first["warning"]
    assert adapter.checks == 1


@pytest.mark.parametrize("answer", [False, None, RuntimeError("driver text")])
def test_list_tables_stays_silent_without_a_clear_yes(answer):
    service, _, _ = make_service(make_config(), adapter=WritableAdapter(answer))

    assert "warning" not in service.list_tables("local")


def test_list_sources_counts_down_the_calls_that_are_left():
    service, _, _ = make_service(make_config(budget=3))

    assert [service.list_sources()["calls_left"] for _ in range(3)] == [2, 1, 0]
    with pytest.raises(Denied, match="restart it"):
        service.list_sources()
