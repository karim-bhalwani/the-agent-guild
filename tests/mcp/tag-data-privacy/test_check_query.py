import sqlite3

import pytest

from tag_data_privacy.adapters.sqlite import SqliteAdapter
from tag_data_privacy.domain.errors import Denied, ReasonCode


@pytest.mark.parametrize(
    ("sql", "expected_column"),
    [
        ("SELECT customer_id FROM customers", "customer_id"),
        (
            "WITH recent AS (SELECT order_id FROM orders) SELECT order_id FROM recent",
            "order_id",
        ),
        ("SELECT customer_id FROM customers;", "customer_id"),
        ("SELECT customer_id FROM customers -- note", "customer_id"),
    ],
)
def test_ac_mcp_5_accepts_read_only_select_forms(sqlite_database, sql, expected_column):
    result = SqliteAdapter(sqlite_database).check_query(sql)

    assert result.valid is True
    assert [(column.name, column.type, column.nullable) for column in result.columns] == [(expected_column, None, None)]
    assert result.error_number is None
    assert result.sqlstate is None
    assert result.message is None
    assert "CANARY" not in repr(result)


@pytest.mark.parametrize(
    "sql",
    [
        "SELECT missing_column FROM customers",
        "SELECT customer_id FROM customers; SELECT customer_id FROM customers",
        "PRAGMA table_info(customers)",
        "SELECT * FROM customers) --",
    ],
)
def test_ac_mcp_5_rejects_invalid_or_non_select_sql(sqlite_database, sql):
    result = SqliteAdapter(sqlite_database).check_query(sql)

    assert result.valid is False
    assert result.columns == ()
    assert result.sqlstate is None
    assert isinstance(result.message, str)
    assert len(result.message) <= 300
    assert result.error_number is None or isinstance(result.error_number, int)
    assert "CANARY" not in repr(result)


def test_ac_mcp_5_delete_check_does_not_change_table_rows(sqlite_database):
    with sqlite3.connect(sqlite_database) as connection:
        before = connection.execute("SELECT COUNT(*) FROM customers").fetchone()[0]

    result = SqliteAdapter(sqlite_database).check_query("DELETE FROM customers")

    with sqlite3.connect(sqlite_database) as connection:
        after = connection.execute("SELECT COUNT(*) FROM customers").fetchone()[0]

    assert result.valid is False
    assert before == 20
    assert after == before


def test_ac_mcp_5_rejects_sql_over_the_documented_length_limit(sqlite_database):
    with pytest.raises(Denied) as error:
        SqliteAdapter(sqlite_database).check_query("x" * 20_001)

    assert error.value.code is ReasonCode.INPUT_TOO_LARGE
    assert str(error.value) == "denied: input_too_large"


def test_ac_mcp_6_materialized_cte_does_not_read_or_leak_source_values(sqlite_database):
    sql = "WITH x AS MATERIALIZED (SELECT json_extract('{}', email) AS q FROM customers) SELECT * FROM x a, x b"

    result = SqliteAdapter(sqlite_database).check_query(sql)

    assert result.valid is True
    assert "CANARY" not in repr(result)


def test_ac_mcp_6_check_query_does_not_depend_on_source_values(sqlite_database):
    sql = (
        "WITH x AS MATERIALIZED (SELECT CASE WHEN email LIKE 'CANARY%' "
        "THEN json('bad') ELSE 1 END AS q FROM customers) SELECT * FROM x a, x b"
    )

    result = SqliteAdapter(sqlite_database).check_query(sql)

    assert result.valid is True
    assert "CANARY" not in repr(result)


def test_ac_mcp_5_checks_a_view_using_its_schema(sqlite_database):
    result = SqliteAdapter(sqlite_database).check_query("SELECT order_id FROM v_orders")

    assert result.valid is True
    assert [(column.name, column.type, column.nullable) for column in result.columns] == [("order_id", None, None)]


def test_ac_mcp_5_strips_mixed_trailing_whitespace_and_semicolons(sqlite_database):
    result = SqliteAdapter(sqlite_database).check_query("SELECT customer_id FROM customers; ;")

    assert result.valid is True
    assert [column.name for column in result.columns] == ["customer_id"]


def test_ac_mcp_5_aborts_query_checks_after_the_configured_time_limit(sqlite_database):
    sql = (
        "WITH x AS MATERIALIZED (WITH RECURSIVE r(n) AS (SELECT 1 UNION ALL SELECT n FROM r) "
        "SELECT count(*) c FROM r) SELECT * FROM x a, x b"
    )

    result = SqliteAdapter(sqlite_database, check_timeout=0.2).check_query(sql)

    assert result.valid is False
    assert result.message == "query check timed out"
    assert result.error_number is None


def test_ac_mcp_5_rejects_a_text_file_as_a_database_with_catalog_error(tmp_path):
    path = tmp_path / "not-a-database.txt"
    path.write_text("not a SQLite database", encoding="utf-8")

    with pytest.raises(Denied) as error:
        SqliteAdapter(path).check_query("SELECT 1")

    assert error.value.code is ReasonCode.METADATA_FAILED
    assert error.value.detail == "stage=execute, sqlstate=none"


@pytest.mark.parametrize(
    "sql",
    [
        "SELECT * FROM pragma_database_list",
        "SELECT load_extension('evil')",
        "ATTACH DATABASE 'other.sqlite' AS other",
        "CREATE TABLE copied AS SELECT * FROM customers",
        "DELETE FROM customers RETURNING customer_id",
    ],
)
def test_check_query_authorizer_refuses_everything_but_reading(sqlite_database, sql):
    result = SqliteAdapter(sqlite_database).check_query(sql)

    assert result.valid is False
    assert result.columns == ()


def test_check_query_still_accepts_views_functions_and_recursion(sqlite_database):
    adapter = SqliteAdapter(sqlite_database)

    for sql in (
        "SELECT order_id FROM v_orders",
        "SELECT count(*), upper(region) FROM customers GROUP BY region",
        "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 5) SELECT i FROM n",
    ):
        assert adapter.check_query(sql).valid is True, sql
