import shutil
import sqlite3

import pytest

from tag_data_privacy.domain.errors import Denied, ReasonCode
from tag_data_privacy.domain.models import Column, ForeignKey, Index, Table, TableDetail
from tag_data_privacy.adapters.sqlite import SqliteAdapter


def assert_no_canary(value):
    assert "CANARY" not in repr(value)


def test_ac_mcp_4_lists_sorted_tables_and_views_without_row_counts(sqlite_database):
    result = SqliteAdapter(sqlite_database).list_tables()

    assert result == [
        Table(schema="main", name="customers", kind="table", row_count=None),
        Table(schema="main", name="orders", kind="table", row_count=None),
        Table(schema="main", name="v_orders", kind="view", row_count=None),
    ]
    assert_no_canary(result)


def test_ac_mcp_4_hides_sqlite_internal_objects(sqlite_database):
    with sqlite3.connect(sqlite_database) as connection:
        connection.execute("CREATE TABLE autoincremented (id INTEGER PRIMARY KEY AUTOINCREMENT)")

    result = SqliteAdapter(sqlite_database).list_tables()

    assert "autoincremented" in [table.name for table in result]
    assert "sqlite_sequence" not in [table.name for table in result]
    assert_no_canary(result)


def test_ac_mcp_4_describes_all_customer_columns_and_primary_key(sqlite_database):
    result = SqliteAdapter(sqlite_database).describe_table("customers")

    assert result == TableDetail(
        schema="main",
        name="customers",
        kind="table",
        columns=(
            Column("customer_id", "INTEGER", False, True, False, None),
            Column("full_name", "TEXT", True, False, False, None),
            Column("email", "TEXT", True, False, False, None),
            Column("national_id", "TEXT", True, False, False, None),
            Column("region", "TEXT", True, False, False, None),
        ),
        primary_key=("customer_id",),
        indexes=(),
    )
    assert_no_canary(result)


def test_ac_mcp_4_describes_index_and_identity_column(sqlite_database):
    result = SqliteAdapter(sqlite_database).describe_table("main.orders")

    assert result.schema == "main"
    assert result.name == "orders"
    assert result.kind == "table"
    assert result.columns == (
        Column("order_id", "INTEGER", False, True, False, None),
        Column("customer_id", "INTEGER", True, False, False, None),
        Column("amount", "REAL", True, False, False, None),
        Column("order_date", "TEXT", True, False, False, None),
    )
    assert result.primary_key == ("order_id",)
    assert result.indexes == (Index("idx_orders_customer", ("customer_id",), False),)
    assert_no_canary(result)


def test_ac_mcp_4_describes_view_without_its_definition(sqlite_database):
    result = SqliteAdapter(sqlite_database).describe_table("v_orders")

    assert result.schema == "main"
    assert result.name == "v_orders"
    assert result.kind == "view"
    assert result.columns == (
        Column("order_id", "INTEGER", True, False, False, None),
        Column("customer_id", "INTEGER", True, False, False, None),
        Column("amount", "REAL", True, False, False, None),
        Column("order_date", "TEXT", True, False, False, None),
    )
    assert result.primary_key == ()
    assert result.indexes == ()
    assert_no_canary(result)


@pytest.mark.parametrize("table", ["orders", "customers"])
def test_ac_mcp_4_lists_foreign_keys_in_both_directions(sqlite_database, table):
    result = SqliteAdapter(sqlite_database).list_relationships(table)
    direction = "outgoing" if table == "orders" else "incoming"

    assert result == [
        ForeignKey(
            name="fk_orders_0",
            table="main.orders",
            columns=("customer_id",),
            references_table="main.customers",
            references_columns=("customer_id",),
            direction=direction,
        )
    ]
    assert_no_canary(result)


def test_ac_mcp_4_relationships_include_schema_qualified_child_and_parent_names(sqlite_database):
    adapter = SqliteAdapter(sqlite_database)
    outgoing = adapter.list_relationships("orders")
    incoming = adapter.list_relationships("customers")

    assert [
        (getattr(item, "table", None), item.references_table, item.direction)
        for item in outgoing + incoming
    ] == [
        ("main.orders", "main.customers", "outgoing"),
        ("main.orders", "main.customers", "incoming"),
    ]


def test_ac_mcp_4_self_referencing_foreign_key_is_returned_in_both_directions(tmp_path):
    path = tmp_path / "self-reference.sqlite"
    with sqlite3.connect(path) as connection:
        connection.execute(
            "CREATE TABLE employees (employee_id INTEGER PRIMARY KEY, manager_id INTEGER REFERENCES employees)"
        )

    result = SqliteAdapter(path).list_relationships("employees")

    assert [
        (getattr(item, "table", None), item.references_table, item.direction)
        for item in result
    ] == [
        ("main.employees", "main.employees", "incoming"),
        ("main.employees", "main.employees", "outgoing"),
    ]


def test_ac_mcp_4_table_without_foreign_keys_returns_empty_relationships(tmp_path):
    path = tmp_path / "no-foreign-keys.sqlite"
    with sqlite3.connect(path) as connection:
        connection.execute("CREATE TABLE standalone (id INTEGER PRIMARY KEY)")

    assert SqliteAdapter(path).list_relationships("standalone") == []


def test_ac_mcp_4_groups_composite_foreign_keys_and_uses_implicit_parent_key(tmp_path):
    path = tmp_path / "composite.sqlite"
    connection = sqlite3.connect(path)
    connection.executescript(
        """
        CREATE TABLE parent (
            parent_a INTEGER,
            parent_b INTEGER,
            PRIMARY KEY (parent_a, parent_b)
        );
        CREATE TABLE child (
            child_a INTEGER,
            child_b INTEGER,
            FOREIGN KEY (child_a, child_b) REFERENCES parent
        );
        """
    )
    connection.close()

    adapter = SqliteAdapter(path)
    outgoing = adapter.list_relationships("child")
    incoming = adapter.list_relationships("parent")

    assert outgoing == [
        ForeignKey(
            "fk_child_0",
            "main.child",
            ("child_a", "child_b"),
            "main.parent",
            ("parent_a", "parent_b"),
            "outgoing",
        )
    ]
    assert incoming == [
        ForeignKey(
            "fk_child_0",
            "main.child",
            ("child_a", "child_b"),
            "main.parent",
            ("parent_a", "parent_b"),
            "incoming",
        )
    ]
    assert_no_canary(outgoing)
    assert_no_canary(incoming)


def test_ac_mcp_4_missing_parent_with_implicit_key_has_no_reference_columns(tmp_path):
    path = tmp_path / "orphan.sqlite"
    connection = sqlite3.connect(path)
    connection.execute("CREATE TABLE orphan (a INTEGER REFERENCES missing_parent)")
    connection.close()

    result = SqliteAdapter(path).list_relationships("orphan")

    assert result == [
        ForeignKey("fk_orphan_0", "main.orphan", ("a",), "main.missing_parent", (), "outgoing")
    ]


def test_ac_mcp_4_reports_computed_columns_and_expression_indexes(tmp_path):
    path = tmp_path / "computed.sqlite"
    connection = sqlite3.connect(path)
    connection.executescript(
        """
        CREATE TABLE records (
            record_id INTEGER PRIMARY KEY,
            full_name TEXT,
            short_code VARCHAR(20),
            normalized_name TEXT GENERATED ALWAYS AS (lower(full_name)) VIRTUAL
        );
        CREATE INDEX idx_record_expression ON records(lower(full_name));
        CREATE UNIQUE INDEX idx_short_code_unique ON records(short_code);
        """
    )
    connection.close()

    result = SqliteAdapter(path).describe_table("records")

    assert result.columns == (
        Column("record_id", "INTEGER", False, True, False, None),
        Column("full_name", "TEXT", True, False, False, None),
        Column("short_code", "VARCHAR(20)", True, False, False, 20),
        Column("normalized_name", "TEXT", True, False, True, None),
    )
    assert result.indexes == (
        Index("idx_record_expression", ("<expression>",), False),
        Index("idx_short_code_unique", ("short_code",), True),
    )
    assert_no_canary(result)


def test_ac_mcp_4_uses_stored_table_name_and_rejects_case_variant_internal_name(sqlite_database):
    adapter = SqliteAdapter(sqlite_database)
    with sqlite3.connect(sqlite_database) as connection:
        connection.execute("CREATE TABLE autoincremented (id INTEGER PRIMARY KEY AUTOINCREMENT)")

    assert adapter.describe_table("CUSTOMERS").name == "customers"
    with pytest.raises(Denied) as error:
        adapter.describe_table("SQLITE_SEQUENCE")
    assert error.value.code is ReasonCode.UNKNOWN_TABLE


def test_ac_mcp_4_sets_max_length_only_for_character_or_binary_types(tmp_path):
    path = tmp_path / "column-lengths.sqlite"
    connection = sqlite3.connect(path)
    connection.execute(
        "CREATE TABLE lengths (decimal_value DECIMAL(10), national_value NVARCHAR(30), text_value VARCHAR(20))"
    )
    connection.close()

    result = SqliteAdapter(path).describe_table("lengths")

    assert [(column.name, column.max_length) for column in result.columns] == [
        ("decimal_value", None),
        ("national_value", 30),
        ("text_value", 20),
    ]


def test_ac_mcp_4_supports_paths_with_spaces_and_number_signs(tmp_path, sqlite_database):
    path = tmp_path / "copied # database.sqlite"
    shutil.copyfile(sqlite_database, path)

    result = SqliteAdapter(path).list_tables()

    assert len(result) == 3
    assert_no_canary(result)


def test_ac_mcp_4_rejects_unknown_table_without_leaking_details(sqlite_database):
    with pytest.raises(Denied) as error:
        SqliteAdapter(sqlite_database).describe_table("secret_table")

    assert error.value.code is ReasonCode.UNKNOWN_TABLE
    assert str(error.value) == "denied: unknown_table"
    assert_no_canary(error.value)


def test_ac_mcp_4_sanitizes_missing_database_errors(tmp_path):
    missing = tmp_path / "CANARY private path.sqlite"

    with pytest.raises(Denied) as error:
        SqliteAdapter(missing).list_tables()

    assert error.value.code is ReasonCode.METADATA_FAILED
    assert error.value.detail == "stage=connect, sqlstate=none"
    assert str(missing) not in repr(error.value)
    assert_no_canary(error.value)


def test_ac_mcp_4_accepts_hidden_schema_qualified_names(sqlite_database):
    result = SqliteAdapter(sqlite_database).describe_table("main.customers")

    assert result.schema == "main"
    assert result.name == "customers"
