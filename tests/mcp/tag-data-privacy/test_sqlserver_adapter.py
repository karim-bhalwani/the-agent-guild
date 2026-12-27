import traceback

import pytest

from tag_data_privacy.adapters import sqlserver
from tag_data_privacy.adapters.sqlserver import SqlServerAdapter
from tag_data_privacy.domain.errors import Denied, ReasonCode
from tag_data_privacy.domain.models import Column, ForeignKey, Index, QueryCheck, Table, TableDetail
from fakes import FakeConnect, FakeConnection, ScriptedResult, odbc_error


def description(*names):
    return tuple((name, None, None, None, None, None, None) for name in names)


def test_ac_mcp_3_connect_failure_reports_native_number_without_driver_trace():
    message = (
        "[HY000] [Microsoft][ODBC Driver 18 for SQL Server][SQL Server]"
        "Database 'd' on server 'secret-host' is not currently available. (40613) (SQLDriverConnect); "
        "[HY000] [SQL Server]secret-host unavailable (40613)"
    )
    adapter = SqlServerAdapter("unused", connect=FakeConnect(error=odbc_error("HY000", message)))

    with pytest.raises(Denied) as caught:
        adapter.list_tables()

    assert str(caught.value) == "denied: metadata_failed (stage=connect, sqlstate=HY000, error=40613)"
    assert "secret-host" not in "".join(traceback.format_exception(caught.value))


@pytest.mark.parametrize("stage", ["execute", "fetch", "query"])
def test_ac_mcp_3_driver_failures_report_native_number_without_trace(stage):
    error = odbc_error("08006", "[08006] [SQL Server]secret-host unavailable (40613) (SQLExecDirectW)")
    if stage == "fetch":
        script = ScriptedResult([], description(), fetch_error=error)
    else:
        script = error
    statement = sqlserver.CHECK_QUERY_SQL if stage == "query" else sqlserver.LIST_TABLES_SQL
    adapter = SqlServerAdapter("unused", connect=FakeConnect(FakeConnection({statement: script})))

    with pytest.raises(Denied) as caught:
        if stage == "query":
            adapter.check_query("SELECT 1")
        else:
            adapter.list_tables()

    expected_stage = "execute" if stage == "query" else stage
    assert str(caught.value) == f"denied: metadata_failed (stage={expected_stage}, sqlstate=08006, error=40613)"
    assert "secret-host" not in "".join(traceback.format_exception(caught.value))


def run_adapter(connection, call, *, error=None):
    connect = FakeConnect(connection, error)
    adapter = SqlServerAdapter("DSN=caller-only", connect=connect)
    try:
        result = call(adapter)
    except Exception as caught:
        result = caught
    return result, connect, connection


def assert_fixed_statements(connection):
    constants = {value for name, value in vars(sqlserver).items() if name.endswith("_SQL") and isinstance(value, str)}
    assert connection.executed
    assert all(statement in constants for statement, _ in connection.executed)


def assert_caller_bound(connection, caller_text):
    assert all(caller_text not in statement for statement, _ in connection.executed)
    assert any(caller_text in repr(params) for _, params in connection.executed)
    assert_fixed_statements(connection)


def test_ac_mcp_3_lists_user_tables_and_views_with_exact_table_counts():
    connection = FakeConnection(
        {
            sqlserver.LIST_TABLES_SQL: ScriptedResult(
                [
                    ("sales", "Orders", "table", 123456),
                    ("sales", "OrderView", "view", None),
                ],
                description("schema", "name", "kind", "row_count"),
            )
        }
    )

    result, connect, _ = run_adapter(
        connection,
        lambda adapter: adapter.list_tables(schema="CALLER_SCHEMA"),
    )

    assert result == [
        Table("sales", "Orders", "table", 123456),
        Table("sales", "OrderView", "view", None),
    ]
    assert_caller_bound(connection, "CALLER_SCHEMA")
    assert connection.executed[0][1] == ("CALLER_SCHEMA", "CALLER_SCHEMA")
    assert connect.calls == [(("DSN=caller-only",), {"timeout": 30, "autocommit": True})]
    assert connection.timeout == 30
    assert connection.closed


def test_ac_mcp_3_describes_columns_primary_key_and_nonincluded_index_columns():
    assert "c.name, COALESCE(TYPE_NAME(t.system_type_id), t.name)," in sqlserver.DESCRIBE_TABLE_SQL
    connection = FakeConnection(
        {
            sqlserver.DESCRIBE_TABLE_SQL: ScriptedResult(
                [
                    ("sales", "orders", "table", "order_id", "int", None, 4, 10, 0, False, False, 1),
                    ("sales", "orders", "table", "code", "nvarchar", 100, 0, 0, True, False, False, None),
                    ("sales", "orders", "table", "description", "nvarchar", -1, 0, 0, True, False, False, None),
                    ("sales", "orders", "table", "amount", "decimal", None, 10, 2, True, False, False, None),
                    ("sales", "orders", "table", "payload", "varbinary", 4, 0, 0, True, False, False, None),
                ],
                description(
                    "schema_name",
                    "table_name",
                    "kind",
                    "column_name",
                    "type_name",
                    "max_length",
                    "precision",
                    "scale",
                    "nullable",
                    "is_identity",
                    "is_computed",
                    "primary_key_order",
                ),
            ),
            sqlserver.INDEX_COLUMNS_SQL: ScriptedResult(
                [
                    ("PK_orders", True, "order_id", 1, False),
                    ("IX_orders", False, "code", 1, False),
                    ("IX_orders", False, "description", 0, True),
                ],
                description("index_name", "is_unique", "column_name", "key_ordinal", "is_included_column"),
            ),
        }
    )

    result, _, _ = run_adapter(connection, lambda adapter: adapter.describe_table("sales.CALLER_TABLE"))

    assert result == TableDetail(
        "sales",
        "orders",
        "table",
        (
            Column("order_id", "int", False, False, False, None),
            Column("code", "nvarchar(50)", True, False, False, 50),
            Column("description", "nvarchar(max)", True, False, False, None),
            Column("amount", "decimal(10,2)", True, False, False, None),
            Column("payload", "varbinary(4)", True, False, False, None),
        ),
        ("order_id",),
        (Index("PK_orders", ("order_id",), True), Index("IX_orders", ("code",), False)),
    )
    assert len(connection.executed) == 2
    assert_caller_bound(connection, "CALLER_TABLE")


def test_ac_mcp_3_denies_unknown_table_without_leaking_name():
    connection = FakeConnection(
        {
            sqlserver.DESCRIBE_TABLE_SQL: ScriptedResult([], description()),
            sqlserver.INDEX_COLUMNS_SQL: ScriptedResult([], description()),
        }
    )

    result, _, _ = run_adapter(connection, lambda adapter: adapter.describe_table("CALLER_UNKNOWN"))

    assert isinstance(result, Denied)
    assert result.code is ReasonCode.UNKNOWN_TABLE
    assert "CALLER_UNKNOWN" not in repr(result)
    assert_caller_bound(connection, "CALLER_UNKNOWN")


def test_ac_mcp_3_defaults_unqualified_tables_to_dbo():
    connection = FakeConnection(
        {
            sqlserver.DESCRIBE_TABLE_SQL: ScriptedResult(
                [("dbo", "CALLER_TABLE", "view", "code", "varchar", 20, 0, 0, True, False, False, None)],
                description(
                    "schema_name",
                    "table_name",
                    "kind",
                    "column_name",
                    "type_name",
                    "max_length",
                    "precision",
                    "scale",
                    "nullable",
                    "is_identity",
                    "is_computed",
                    "primary_key_order",
                ),
            ),
            sqlserver.INDEX_COLUMNS_SQL: ScriptedResult([], description()),
        }
    )

    result, _, _ = run_adapter(connection, lambda adapter: adapter.describe_table("CALLER_TABLE"))

    assert result.schema == "dbo"
    assert result.name == "CALLER_TABLE"
    assert connection.executed[0][1] == ("dbo", "CALLER_TABLE")
    assert_caller_bound(connection, "CALLER_TABLE")


def test_ac_mcp_3_lists_composite_relationships_in_constraint_order():
    connection = FakeConnection(
        {
            sqlserver.LIST_RELATIONSHIPS_SQL: ScriptedResult(
                [
                    (
                        "FK_orders_customer",
                        "outgoing",
                        "sales.orders",
                        "sales.customers",
                        "customer_b",
                        "customer_b",
                        2,
                    ),
                    (
                        "FK_orders_customer",
                        "outgoing",
                        "sales.orders",
                        "sales.customers",
                        "customer_a",
                        "customer_a",
                        1,
                    ),
                    (
                        "FK_orders_incoming",
                        "incoming",
                        "sales.orders",
                        "sales.orders",
                        "order_a",
                        "order_a",
                        1,
                    ),
                ],
                description(
                    "name",
                    "direction",
                    "table",
                    "references_table",
                    "column_name",
                    "references_column",
                    "constraint_column_id",
                ),
            )
        }
    )

    result, _, _ = run_adapter(connection, lambda adapter: adapter.list_relationships("sales.CALLER_TABLE"))

    assert result == [
        ForeignKey(
            "FK_orders_customer",
            "sales.orders",
            ("customer_a", "customer_b"),
            "sales.customers",
            ("customer_a", "customer_b"),
            "outgoing",
        ),
        ForeignKey("FK_orders_incoming", "sales.orders", ("order_a",), "sales.orders", ("order_a",), "incoming"),
    ]
    assert_caller_bound(connection, "CALLER_TABLE")


def test_ac_mcp_3_returns_both_self_reference_directions_and_qualified_tables():
    connection = FakeConnection(
        {
            sqlserver.LIST_RELATIONSHIPS_SQL: ScriptedResult(
                [
                    ("FK_employee_manager", "outgoing", "hr.employee", "hr.employee", "manager_id", "employee_id", 1),
                    ("FK_employee_manager", "incoming", "hr.employee", "hr.employee", "manager_id", "employee_id", 1),
                ],
                description(
                    "name",
                    "direction",
                    "table",
                    "references_table",
                    "column_name",
                    "references_column",
                    "constraint_column_id",
                ),
            )
        }
    )

    assert "UNION ALL" in sqlserver.LIST_RELATIONSHIPS_SQL
    assert sqlserver.LIST_RELATIONSHIPS_SQL.count("'outgoing' AS direction") == 1
    assert sqlserver.LIST_RELATIONSHIPS_SQL.count("'incoming' AS direction") == 1
    result, _, _ = run_adapter(connection, lambda adapter: adapter.list_relationships("hr.CALLER_TABLE"))

    assert sorted(
        (
            getattr(foreign_key, "table", None),
            foreign_key.references_table,
            foreign_key.direction,
        )
        for foreign_key in result
    ) == [
        ("hr.employee", "hr.employee", "incoming"),
        ("hr.employee", "hr.employee", "outgoing"),
    ]
    assert_caller_bound(connection, "CALLER_TABLE")


def test_ac_mcp_3_returns_empty_relationships_for_table_without_foreign_keys():
    connection = FakeConnection(
        {
            sqlserver.LIST_RELATIONSHIPS_SQL: ScriptedResult(
                [(None, None, None, None, None, None, None)],
                description(
                    "name",
                    "direction",
                    "table",
                    "references_table",
                    "column_name",
                    "references_column",
                    "constraint_column_id",
                ),
            )
        }
    )

    result, _, _ = run_adapter(connection, lambda adapter: adapter.list_relationships("dbo.CALLER_TABLE"))

    assert result == []


def test_ac_mcp_3_denies_unknown_relationship_table():
    connection = FakeConnection({sqlserver.LIST_RELATIONSHIPS_SQL: ScriptedResult([], description())})

    result, _, _ = run_adapter(connection, lambda adapter: adapter.list_relationships("CALLER_UNKNOWN"))

    assert isinstance(result, Denied)
    assert result.code is ReasonCode.UNKNOWN_TABLE
    assert_caller_bound(connection, "CALLER_UNKNOWN")


def test_ac_mcp_3_casts_nullable_schema_parameter_to_a_known_type():
    assert "CAST(? AS nvarchar(128)) IS NULL" in sqlserver.LIST_TABLES_SQL


def test_ac_mcp_3_returns_stored_schema_and_table_casing():
    connection = FakeConnection(
        {
            sqlserver.DESCRIBE_TABLE_SQL: ScriptedResult(
                [("dbo", "orders", "table", "order_id", "int", None, 10, 0, False, False, False, 1)],
                description(
                    "schema_name",
                    "table_name",
                    "kind",
                    "column_name",
                    "type_name",
                    "max_length",
                    "precision",
                    "scale",
                    "nullable",
                    "is_identity",
                    "is_computed",
                    "primary_key_order",
                ),
            ),
            sqlserver.INDEX_COLUMNS_SQL: ScriptedResult([], description()),
        }
    )

    result, _, _ = run_adapter(connection, lambda adapter: adapter.describe_table("DBO.ORDERS"))

    assert result.schema == "dbo"
    assert result.name == "orders"


def test_ac_mcp_3_binds_query_for_description_and_ignores_hidden_columns():
    caller_sql = "SELECT CALLER_SECRET FROM sales.orders"
    connection = FakeConnection(
        {
            sqlserver.CHECK_QUERY_SQL: ScriptedResult(
                [
                    (1, "order_id", "int", False, 0),
                    (2, "hidden", "int", True, 1),
                    (3, "amount", "decimal(10,2)", True, 0),
                ],
                description("column_ordinal", "name", "system_type_name", "is_nullable", "is_hidden"),
            )
        }
    )

    result, _, _ = run_adapter(connection, lambda adapter: adapter.check_query(caller_sql))

    assert result == QueryCheck(
        True,
        (Column("order_id", "int", False), Column("amount", "decimal(10,2)", True)),
    )
    assert connection.executed[0] == (sqlserver.CHECK_QUERY_SQL, (caller_sql,))
    assert_caller_bound(connection, "CALLER_SECRET")


def test_ac_mcp_3_reports_no_result_set():
    connection = FakeConnection({sqlserver.CHECK_QUERY_SQL: ScriptedResult([], description())})

    result, _, _ = run_adapter(connection, lambda adapter: adapter.check_query("UPDATE sales.orders SET x=1"))

    assert result == QueryCheck(False, message="statement returns no result set")


def test_ac_mcp_3_treats_absent_cursor_description_as_no_result_set():
    connection = FakeConnection(
        {
            sqlserver.CHECK_QUERY_SQL: ScriptedResult(
                [],
                None,
                fetch_error=odbc_error("HY000", "No results. Previous SQL was not a query."),
            )
        }
    )

    result, _, _ = run_adapter(connection, lambda adapter: adapter.check_query("UPDATE sales.orders SET x=1"))

    assert result == QueryCheck(False, message="statement returns no result set")


def test_ac_mcp_3_rejects_long_sql_before_connecting():
    adapter = SqlServerAdapter("unused", connect=lambda *_args, **_kwargs: pytest.fail("unexpected connect"))

    with pytest.raises(Denied) as error:
        adapter.check_query("x" * 20_001)

    assert error.value.code is ReasonCode.INPUT_TOO_LARGE


def test_ac_mcp_3_redacts_connect_errors_and_always_closes_successful_connections():
    failure = odbc_error("08001", "server.example login SECRETPW failed")
    result, _, _ = run_adapter(None, lambda adapter: adapter.list_tables(), error=failure)

    assert isinstance(result, Denied)
    assert result.code is ReasonCode.METADATA_FAILED
    assert result.detail == "stage=connect, sqlstate=08001"
    assert "server.example" not in str(result) + repr(result)
    assert "SECRETPW" not in str(result) + repr(result)

    connection = FakeConnection({sqlserver.LIST_TABLES_SQL: ScriptedResult([], description())})
    _, _, _ = run_adapter(connection, lambda adapter: adapter.list_tables())
    assert connection.closed


def test_ac_mcp_3_closes_connection_if_setting_timeout_fails():
    class TimeoutFailureConnection:
        closed = False

        @property
        def timeout(self):
            return None

        @timeout.setter
        def timeout(self, _value):
            raise RuntimeError("private connection detail")

        def close(self):
            self.closed = True

    connection = TimeoutFailureConnection()
    result, _, _ = run_adapter(connection, lambda adapter: adapter.list_tables())

    assert isinstance(result, Denied)
    assert result.code is ReasonCode.METADATA_FAILED
    assert result.detail == "stage=connect, sqlstate=none"
    assert "private connection detail" not in repr(result)
    assert connection.closed


@pytest.mark.parametrize(
    ("sqlstate", "expected"),
    [
        ("08006", ("denied", "stage=execute, sqlstate=08006")),
        ("HYT00", ("denied", "stage=execute, sqlstate=HYT00")),
        ("HYT01", ("denied", "stage=execute, sqlstate=HYT01")),
        (None, ("denied", "stage=execute, sqlstate=none")),
    ],
)
def test_ac_mcp_3_maps_connection_and_timeout_query_errors(sqlstate, expected):
    connection = FakeConnection({sqlserver.CHECK_QUERY_SQL: odbc_error(sqlstate, "private driver detail")})

    result, _, _ = run_adapter(connection, lambda adapter: adapter.check_query("SELECT 1"))

    assert isinstance(result, Denied)
    assert result.code is ReasonCode.METADATA_FAILED
    assert result.detail == expected[1]
    assert "private driver detail" not in repr(result)
    assert connection.closed


def test_ac_mcp_3_returns_sanitized_compile_error_and_native_number():
    connection = FakeConnection(
        {
            sqlserver.CHECK_QUERY_SQL: odbc_error(
                "42000",
                "[Microsoft][ODBC Driver 18 for SQL Server][SQL Server]Invalid object name 'caller_table'. (208) (SQLExecDirectW)",
            )
        }
    )

    result, _, _ = run_adapter(connection, lambda adapter: adapter.check_query("SELECT * FROM caller_table"))

    assert result == QueryCheck(
        False,
        error_number=208,
        sqlstate="42000",
        message="Invalid object name 'caller_table'.",
    )
    assert_caller_bound(connection, "caller_table")
    assert connection.closed


@pytest.mark.parametrize(
    ("driver_message", "sqlstate", "expected_number", "expected_message"),
    [
        (
            "[42S02] [Microsoft][ODBC Driver 18 for SQL Server][SQL Server]"
            "Invalid object name 'nope'. (208) (SQLExecDirectW); "
            "[42S02] [Microsoft][ODBC Driver 18 for SQL Server][SQL Server]"
            "The batch could not be analyzed because of compile errors. (11501)",
            "42S02",
            208,
            "Invalid object name 'nope'.",
        ),
        (
            "[42S02] [Microsoft][ODBC Driver 18 for SQL Server][SQL Server]"
            "Invalid object name 'nope'. (208) (SQLExecDirectW)",
            "42S02",
            208,
            "Invalid object name 'nope'.",
        ),
        (
            "[42S02] [Microsoft] [ODBC Driver 18 for SQL Server] [SQL Server]"
            "Invalid object name 'nope'. (208)",
            "42S02",
            208,
            "Invalid object name 'nope'.",
        ),
        (
            "[42000] [Microsoft][SQL Server]Invalid name 'a;b'. (208)",
            "42000",
            208,
            "Invalid name 'a;b'.",
        ),
        (
            "[42S02] [Microsoft][SQL Server]Invalid column name '[a]'.",
            "42S02",
            None,
            "Invalid column name '[a]'.",
        ),
    ],
)
def test_ac_mcp_3_parses_only_the_first_odbc_error(
    driver_message,
    sqlstate,
    expected_number,
    expected_message,
):
    connection = FakeConnection(
        {sqlserver.CHECK_QUERY_SQL: odbc_error(sqlstate, driver_message)}
    )

    result, _, _ = run_adapter(connection, lambda adapter: adapter.check_query("SELECT 1"))

    assert result.error_number == expected_number
    assert result.sqlstate == sqlstate
    assert result.message == expected_message


def test_ac_mcp_3_truncates_sanitized_compile_errors_to_300_characters():
    connection = FakeConnection({sqlserver.CHECK_QUERY_SQL: odbc_error("42000", "[SQL Server]" + ("x" * 350))})

    result, _, _ = run_adapter(connection, lambda adapter: adapter.check_query("SELECT 1"))

    assert result.valid is False
    assert result.sqlstate == "42000"
    assert result.message == "x" * 300


@pytest.mark.parametrize("sqlstate", ["abcdefg", "12-45"])
def test_ac_mcp_3_rejects_malformed_sqlstate_values(sqlstate):
    connection = FakeConnection({sqlserver.CHECK_QUERY_SQL: odbc_error(sqlstate, "private detail")})

    result, _, _ = run_adapter(connection, lambda adapter: adapter.check_query("SELECT 1"))

    assert isinstance(result, Denied)
    assert result.code is ReasonCode.METADATA_FAILED
    assert result.detail == "stage=execute, sqlstate=none"


def test_ac_mcp_3_classifies_check_fetch_errors_like_execution_errors():
    compile_connection = FakeConnection(
        {
            sqlserver.CHECK_QUERY_SQL: ScriptedResult(
                [],
                description("column_ordinal", "name", "system_type_name", "is_nullable", "is_hidden"),
                fetch_error=odbc_error("42000", "[SQL Server]Invalid object name. (208) (SQLExecDirectW)"),
            )
        }
    )
    timeout_connection = FakeConnection(
        {
            sqlserver.CHECK_QUERY_SQL: ScriptedResult(
                [],
                description("column_ordinal", "name", "system_type_name", "is_nullable", "is_hidden"),
                fetch_error=odbc_error("HYT00", "private timeout detail"),
            )
        }
    )

    compile_result, _, _ = run_adapter(compile_connection, lambda adapter: adapter.check_query("SELECT 1"))
    timeout_result, _, _ = run_adapter(timeout_connection, lambda adapter: adapter.check_query("SELECT 1"))

    assert compile_result == QueryCheck(
        False,
        error_number=208,
        sqlstate="42000",
        message="Invalid object name.",
    )
    assert isinstance(timeout_result, Denied)
    assert timeout_result.code is ReasonCode.METADATA_FAILED
    assert timeout_result.detail == "stage=execute, sqlstate=HYT00"
    assert_fixed_statements(compile_connection)
    assert_fixed_statements(timeout_connection)


def test_ac_mcp_3_catalog_execute_and_fetch_errors_are_denied_by_stage():
    execute_connection = FakeConnection({sqlserver.LIST_TABLES_SQL: odbc_error("42000", "private")})
    execute_result, _, _ = run_adapter(execute_connection, lambda adapter: adapter.list_tables())

    fetch_connection = FakeConnection(
        {sqlserver.LIST_TABLES_SQL: ScriptedResult([], description(), fetch_error=odbc_error("42000", "private"))}
    )
    fetch_result, _, _ = run_adapter(fetch_connection, lambda adapter: adapter.list_tables())

    assert isinstance(execute_result, Denied)
    assert execute_result.code is ReasonCode.METADATA_FAILED
    assert execute_result.detail == "stage=execute, sqlstate=42000"
    assert isinstance(fetch_result, Denied)
    assert fetch_result.code is ReasonCode.METADATA_FAILED
    assert fetch_result.detail == "stage=fetch, sqlstate=42000"
    assert execute_connection.closed
    assert fetch_connection.closed


def test_ac_mcp_3_cursor_creation_errors_are_sanitized_as_execute_failures():
    class CursorFailureConnection(FakeConnection):
        def cursor(self):
            raise odbc_error("HYT00", "private cursor detail")

    catalog_connection = CursorFailureConnection({})
    query_connection = CursorFailureConnection({})
    catalog_result, _, _ = run_adapter(catalog_connection, lambda adapter: adapter.list_tables())
    query_result, _, _ = run_adapter(query_connection, lambda adapter: adapter.check_query("SELECT 1"))

    assert isinstance(catalog_result, Denied)
    assert catalog_result.detail == "stage=execute, sqlstate=HYT00"
    assert isinstance(query_result, Denied)
    assert query_result.detail == "stage=execute, sqlstate=HYT00"
    assert catalog_connection.closed
    assert query_connection.closed


def test_ac_mcp_3_all_catalog_statements_bind_caller_supplied_names():
    for sql, params in [
        (sqlserver.LIST_TABLES_SQL, ("caller_schema", "caller_schema")),
        (sqlserver.DESCRIBE_TABLE_SQL, ("caller_schema", "caller_table")),
        (sqlserver.INDEX_COLUMNS_SQL, ("caller_schema", "caller_table")),
        (sqlserver.LIST_RELATIONSHIPS_SQL, ("caller_schema", "caller_table")),
        (sqlserver.CHECK_QUERY_SQL, ("SELECT caller_value",)),
    ]:
        assert "caller_" not in sql
        assert "?" in sql
        assert len(params) > 0


@pytest.mark.parametrize(("value", "expected"), [(1, True), (0, False)])
def test_login_can_write_reads_the_effective_database_permissions(value, expected):
    connection = FakeConnection({sqlserver.LOGIN_CAN_WRITE_SQL: ScriptedResult([(value,)], None)})

    assert SqlServerAdapter("test", FakeConnect(connection)).login_can_write() is expected
    assert connection.closed is True


def test_login_can_write_is_unknown_when_the_check_fails():
    error = odbc_error("42000", "private driver message")
    connection = FakeConnection({sqlserver.LOGIN_CAN_WRITE_SQL: error})

    assert SqlServerAdapter("test", FakeConnect(connection)).login_can_write() is None
    assert SqlServerAdapter("test", FakeConnect(error=error)).login_can_write() is None
