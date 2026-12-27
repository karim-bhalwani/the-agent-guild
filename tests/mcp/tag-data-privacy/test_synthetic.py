import hashlib
import json
import string
import sqlite3
import time as time_module
import uuid
from datetime import date, datetime, time

import pytest

from tag_data_privacy.adapters.synthetic_store import SyntheticStore
from tag_data_privacy.domain.config import Config, DataSourceConfig, ExtractsConfig, MetadataConfig, SyntheticConfig
from tag_data_privacy.domain.errors import Denied, ReasonCode
from tag_data_privacy.domain.models import Column, ForeignKey, Index, TableDetail
from tag_data_privacy.domain.synthetic import SyntheticTable, SyntheticValue, generate_synthetic
from tag_data_privacy.service import Service


def detail(
    schema: str,
    name: str,
    columns: tuple[Column, ...],
    primary_key: tuple[str, ...] = (),
    indexes: tuple[Index, ...] = (),
) -> TableDetail:
    return TableDetail(schema, name, "table", columns, primary_key, indexes)


def column_index(generated, name: str) -> int:
    return next(index for index, (column_name, _) in enumerate(generated.columns) if column_name == name)


def stored_table(rows: tuple[tuple[SyntheticValue, ...], ...]) -> SyntheticTable:
    return SyntheticTable("sample", "dbo.sample", (("id", "INTEGER"), ("value", "TEXT")), rows)


def numeric_values(values: list[SyntheticValue]) -> list[int | float]:
    assert all(isinstance(value, (int, float)) for value in values)
    return [value for value in values if isinstance(value, (int, float))]


def string_values(values: list[SyntheticValue]) -> list[str]:
    assert all(isinstance(value, str) for value in values)
    return [value for value in values if isinstance(value, str)]


def file_snapshot(folder):
    return {path.name: hashlib.sha256(path.read_bytes()).hexdigest() for path in folder.iterdir() if path.is_file()}


def local_config(*, max_tables: int = 10, max_rows_per_table: int = 1_000) -> Config:
    return Config(
        version=1,
        data_sources={"local": DataSourceConfig("sqlite", path_env="TAG_DP_LOCAL_SQLITE")},
        metadata=MetadataConfig(),
        extracts=ExtractsConfig(),
        synthetic=SyntheticConfig(max_tables=max_tables, max_rows_per_table=max_rows_per_table),
        blocked_column_names=(),
        blocked_column_words=(),
        max_calls_per_process=500,
    )


def test_ac_mcp_9_seed_is_deterministic_and_independent_per_table():
    target = detail(
        "dbo",
        "target",
        (Column("id", "int", False), Column("value", "int", False)),
        ("id",),
    )
    unrelated = detail("dbo", "unrelated", (Column("value", "int", False),))

    baseline = generate_synthetic([target], [], 30, 17)[0]
    same_seed = generate_synthetic([target], [], 30, 17)[0]
    other_seed = generate_synthetic([target], [], 30, 18)[0]
    with_unrelated = generate_synthetic([unrelated, target], [], 30, 17)[1]

    assert baseline.rows == same_seed.rows == with_unrelated.rows
    assert baseline.rows != other_seed.rows


def test_ac_mcp_9_maps_every_source_type_and_bounds_numeric_values():
    types = (
        ("bit_value", "bit", "INTEGER"),
        ("boolean_value", "BOOLEAN", "INTEGER"),
        ("tiny_value", "tinyint", "INTEGER"),
        ("small_value", "smallint", "INTEGER"),
        ("int_value", "InT", "INTEGER"),
        ("big_value", "bigint", "INTEGER"),
        ("other_int", "counterint", "INTEGER"),
        ("decimal_value", "decimal(3,1)", "REAL"),
        ("numeric_value", "NUMERIC(5,3)", "REAL"),
        ("money_value", "money", "REAL"),
        ("smallmoney_value", "smallmoney", "REAL"),
        ("float_value", "float", "REAL"),
        ("real_value", "real", "REAL"),
        ("double_value", "double", "REAL"),
        ("date_value", "date", "TEXT"),
        ("datetime_value", "datetime", "TEXT"),
        ("datetime2_value", "datetime2", "TEXT"),
        ("smalldatetime_value", "smalldatetime", "TEXT"),
        ("offset_value", "datetimeoffset", "TEXT"),
        ("timestamp_value", "timestamp", "TEXT"),
        ("time_value", "time", "TEXT"),
        ("guid_value", "uniqueidentifier", "TEXT"),
        ("unknown_value", "MysteryType", "TEXT"),
        ("nvarchar_value", "nvarchar(50)", "TEXT"),
    )
    source = detail("dbo", "types", tuple(Column(name, type_name, False) for name, type_name, _ in types))

    generated = generate_synthetic([source], [], 300, 17)[0]

    assert generated.columns == tuple((name, sqlite_type) for name, _, sqlite_type in types)
    values = {name: [row[index] for row in generated.rows] for index, (name, _) in enumerate(generated.columns)}
    assert set(values["bit_value"]) <= {0, 1}
    assert set(values["boolean_value"]) <= {0, 1}
    assert all(0 <= value <= 255 for value in numeric_values(values["tiny_value"]))
    for name in ("small_value", "int_value", "big_value", "other_int"):
        assert all(0 <= value <= 1_000 for value in numeric_values(values[name]))
    assert all(0 <= value <= 99.9 and round(value, 1) == value for value in numeric_values(values["decimal_value"]))
    assert all(0 <= value <= 99.999 and round(value, 3) == value for value in numeric_values(values["numeric_value"]))
    for name in ("money_value", "smallmoney_value", "float_value", "real_value", "double_value"):
        assert all(0 <= value <= 10_000 and round(value, 2) == value for value in numeric_values(values[name]))
    assert all(
        date(2020, 1, 1) <= date.fromisoformat(value) <= date(2025, 6, 23)
        for value in string_values(values["date_value"])
    )
    for name in ("datetime_value", "datetime2_value", "smalldatetime_value", "timestamp_value"):
        assert all(datetime.fromisoformat(value).year in range(2020, 2026) for value in string_values(values[name]))
    assert all(value.endswith(" +00:00") for value in string_values(values["offset_value"]))
    assert all(str(uuid.UUID(value)) == value for value in string_values(values["guid_value"]))
    assert all(time.fromisoformat(value) for value in string_values(values["time_value"]))
    assert all(value.startswith("unknown_value_") for value in string_values(values["unknown_value"]))
    assert all(
        value.startswith("nvarchar_value_") and len(value) <= 50 for value in string_values(values["nvarchar_value"])
    )


def test_ac_mcp_9_identity_primary_and_single_unique_keys_are_one_based_and_never_null():
    source = detail(
        "dbo",
        "keys",
        (
            Column("identity_id", "int", True, is_identity=True),
            Column("primary_id", "int", True),
            Column("unique_id", "int", True),
            Column("nullable", "int", True),
        ),
        ("primary_id",),
        (Index("UQ_keys_unique", ("unique_id",), True),),
    )

    generated = generate_synthetic([source], [], 25, 17)[0]

    for key in ("identity_id", "primary_id", "unique_id"):
        index = column_index(generated, key)
        assert [row[index] for row in generated.rows] == list(range(1, 26))


def test_ac_mcp_9_nullable_columns_have_ten_percent_nulls_and_other_nullability_never_does():
    source = detail(
        "dbo",
        "nulls",
        (
            Column("nullable_true", "int", True),
            Column("nullable_false", "int", False),
            Column("nullable_unknown", "int", None),
        ),
    )

    generated = generate_synthetic([source], [], 1_000, 17)[0]

    null_count = sum(row[0] is None for row in generated.rows)
    assert 50 <= null_count <= 150
    assert all(row[1] is not None and row[2] is not None for row in generated.rows)


def test_ac_mcp_9_strings_respect_short_lengths_and_key_strings_remain_distinct():
    source = detail(
        "dbo",
        "strings",
        (
            Column("one_char", "nvarchar(1)", False, max_length=1),
            Column("two_chars", "nchar(2)", False, max_length=2),
            Column("key_code", "nchar(2)", False, max_length=2),
        ),
        ("key_code",),
    )

    generated = generate_synthetic([source], [], 200, 17)[0]
    one_index = column_index(generated, "one_char")
    two_index = column_index(generated, "two_chars")
    key_index = column_index(generated, "key_code")

    one_values = string_values([row[one_index] for row in generated.rows])
    two_values = string_values([row[two_index] for row in generated.rows])
    key_values = string_values([row[key_index] for row in generated.rows])
    assert all(len(value) <= 1 for value in one_values)
    assert all(len(value) <= 2 for value in two_values + key_values)
    assert len(set(key_values)) == 200
    assert len(set(two_values)) > 1
    assert all(set(value) <= set(string.digits + string.ascii_lowercase) for value in key_values)


def test_ac_mcp_9_foreign_keys_resolve_parent_listed_after_child_and_three_table_chain():
    child = detail("dbo", "child", (Column("parent_id", "int", False),))
    middle = detail("dbo", "middle", (Column("root_id", "int", False), Column("id", "int", False)), ("id",))
    root = detail("dbo", "root", (Column("id", "int", False),), ("id",))
    relationships = [
        ForeignKey("FK_child_middle", "dbo.child", ("parent_id",), "dbo.middle", ("id",), "outgoing"),
        ForeignKey("FK_middle_root", "dbo.middle", ("root_id",), "dbo.root", ("id",), "outgoing"),
    ]

    generated = generate_synthetic([child, middle, root], relationships, 40, 17)
    rows_by_table = {table.source_table: table for table in generated}
    child_rows = rows_by_table["dbo.child"].rows
    middle_rows = rows_by_table["dbo.middle"].rows
    root_rows = rows_by_table["dbo.root"].rows
    child_parent = column_index(rows_by_table["dbo.child"], "parent_id")
    middle_id = column_index(rows_by_table["dbo.middle"], "id")
    middle_root = column_index(rows_by_table["dbo.middle"], "root_id")
    root_id = column_index(rows_by_table["dbo.root"], "id")

    assert {row[child_parent] for row in child_rows} <= {row[middle_id] for row in middle_rows}
    assert {row[middle_root] for row in middle_rows} <= {row[root_id] for row in root_rows}


def test_ac_mcp_9_foreign_keys_support_self_reference_and_two_table_cycle():
    first = detail("dbo", "first", (Column("id", "int", False), Column("second_id", "int", False)), ("id",))
    second = detail("dbo", "second", (Column("id", "int", False), Column("first_id", "int", False)), ("id",))
    relationships = [
        ForeignKey("FK_first_second", "dbo.first", ("second_id",), "dbo.second", ("id",), "outgoing"),
        ForeignKey("FK_second_first", "dbo.second", ("first_id",), "dbo.first", ("id",), "outgoing"),
    ]

    generated = generate_synthetic([first, second], relationships, 20, 17)
    rows_by_table = {table.source_table: table.rows for table in generated}

    assert len(generated) == 2
    assert all(len(table.rows) == 20 for table in generated)
    assert {row[1] for row in rows_by_table["dbo.first"]} <= {row[0] for row in rows_by_table["dbo.second"]}
    assert {row[1] for row in rows_by_table["dbo.second"]} <= {row[0] for row in rows_by_table["dbo.first"]}


def test_ac_mcp_9_composite_foreign_key_copies_both_columns_from_one_parent_row():
    parent = detail(
        "dbo",
        "parent",
        (Column("part_a", "int", False), Column("part_b", "int", False)),
        ("part_a", "part_b"),
    )
    child = detail("dbo", "child", (Column("a", "int", False), Column("b", "int", False)))
    relationship = ForeignKey(
        "FK_child_parent",
        "dbo.child",
        ("a", "b"),
        "dbo.parent",
        ("part_a", "part_b"),
        "outgoing",
    )

    generated = generate_synthetic([child, parent], [relationship], 100, 17)
    rows = {table.source_table: table.rows for table in generated}
    child_pairs = {(row[0], row[1]) for row in rows["dbo.child"]}
    parent_pairs = {(row[0], row[1]) for row in rows["dbo.parent"]}

    assert child_pairs <= parent_pairs


def test_ac_mcp_9_primary_key_foreign_key_rows_copy_distinct_parent_rows():
    parent = detail(
        "dbo",
        "parent",
        (Column("id", "nvarchar(20)", False, max_length=20),),
        ("id",),
    )
    child = detail(
        "dbo",
        "child",
        (Column("parent_id", "nvarchar(20)", False, max_length=20),),
        ("parent_id",),
    )
    relationship = ForeignKey("FK_child_parent", "dbo.child", ("parent_id",), "dbo.parent", ("id",), "outgoing")

    generated = generate_synthetic([child, parent], [relationship], 50, 17)
    parent_rows = next(table.rows for table in generated if table.source_table == "dbo.parent")
    child_rows = next(table.rows for table in generated if table.source_table == "dbo.child")

    assert [row[0] for row in child_rows] == [row[0] for row in parent_rows]
    assert len({row[0] for row in child_rows}) == 50


def test_ac_mcp_9_nullable_foreign_key_is_sometimes_null_and_self_references_resolve():
    parent = detail("dbo", "parent", (Column("id", "int", False),), ("id",))
    child = detail("dbo", "child", (Column("parent_id", "int", True),))
    self_referencing = detail(
        "dbo",
        "self_ref",
        (Column("parent_id", "int", True), Column("id", "int", False)),
        ("id",),
    )
    relationships = [
        ForeignKey("FK_child_parent", "dbo.child", ("parent_id",), "dbo.parent", ("id",), "outgoing"),
        ForeignKey("FK_self", "dbo.self_ref", ("parent_id",), "dbo.self_ref", ("id",), "outgoing"),
    ]

    generated = generate_synthetic([child, self_referencing, parent], relationships, 1_000, 17)
    child_rows = next(table.rows for table in generated if table.source_table == "dbo.child")
    self_rows = next(table.rows for table in generated if table.source_table == "dbo.self_ref")
    parent_ids = {row[0] for row in next(table.rows for table in generated if table.source_table == "dbo.parent")}
    self_ids = {row[1] for row in self_rows}

    assert 50 <= sum(row[0] is None for row in child_rows) <= 150
    assert {row[0] for row in self_rows if row[0] is not None} <= self_ids
    assert {row[0] for row in child_rows if row[0] is not None} <= parent_ids


def test_ac_mcp_9_nullable_foreign_key_nulls_are_grouped_and_external_parents_stay_bounded():
    parent = detail("dbo", "parent", (Column("id", "int", False), Column("part", "int", False)), ("id", "part"))
    child = detail(
        "dbo",
        "child",
        (Column("parent_a", "int", True), Column("parent_b", "int", True)),
    )
    outside_child = detail("dbo", "outside_child", (Column("external_id", "int", False),))
    relationships = [
        ForeignKey(
            "FK_child_parent",
            "dbo.child",
            ("parent_a", "parent_b"),
            "dbo.parent",
            ("id", "part"),
            "outgoing",
        ),
        ForeignKey(
            "FK_outside_parent",
            "dbo.outside_child",
            ("external_id",),
            "dbo.not_requested",
            ("id",),
            "outgoing",
        ),
    ]

    generated = generate_synthetic([child, parent, outside_child], relationships, 1_000, 17)
    child_rows = next(table.rows for table in generated if table.source_table == "dbo.child")
    outside_rows = next(table.rows for table in generated if table.source_table == "dbo.outside_child")
    null_pairs = [(row[0] is None, row[1] is None) for row in child_rows]

    assert 50 <= sum(first for first, _ in null_pairs) <= 150
    assert all(first == second for first, second in null_pairs)
    assert all(1 <= value <= 1_000 for value in numeric_values([row[0] for row in outside_rows]))


def test_ac_mcp_9_table_and_column_names_are_disambiguated_case_insensitively():
    first = detail(
        "dbo",
        "a_b",
        (Column("Value", "int", False), Column("value", "int", False)),
    )
    second = detail("dbo_a", "b", (Column("item", "int", False),))
    third = detail("DBO", "A_B", (Column("item", "int", False),))

    generated = generate_synthetic([first, second, third], [], 2, 17)

    assert [table.name for table in generated] == ["dbo_a_b", "dbo_a_b_2", "DBO_A_B_3"]
    assert [name for name, _ in generated[0].columns] == ["Value", "value_2"]


def test_ac_mcp_9_synthetic_query_before_create_is_not_found(tmp_path):
    store = SyntheticStore(tmp_path)

    with pytest.raises(Denied) as caught:
        store.query("local", "SELECT 1")

    assert caught.value.code is ReasonCode.SYNTHETIC_NOT_FOUND
    assert (tmp_path / "synthetic").is_dir()


def test_ac_mcp_9_store_returns_query_columns_rows_and_truncation_shapes(tmp_path):
    store = SyntheticStore(tmp_path)
    store.create("local", (stored_table(((1, "one"), (2, "two"), (3, "three"))),))

    complete = store.query("local", 'SELECT id, value FROM "sample" ORDER BY id', limit=3)
    limited = store.query("local", 'SELECT id, value FROM "sample" ORDER BY id', limit=2)

    assert complete == {
        "columns": ["id", "value"],
        "rows": [[1, "one"], [2, "two"], [3, "three"]],
        "truncated": False,
    }
    assert limited == {"columns": ["id", "value"], "rows": [[1, "one"], [2, "two"]], "truncated": True}


@pytest.mark.parametrize(("limit", "expected_rows", "truncated"), [(0, 0, True), (-4, 0, True), (1_500, 1_000, True)])
def test_ac_mcp_9_query_limits_are_clamped_and_negative_values_count_as_zero(
    tmp_path,
    limit,
    expected_rows,
    truncated,
):
    rows = tuple((index, f"value-{index}") for index in range(1_205))
    store = SyntheticStore(tmp_path)
    store.create("local", (stored_table(rows),))

    result = store.query("local", 'SELECT id, value FROM "sample" ORDER BY id', limit=limit)

    assert len(result["rows"]) == expected_rows
    assert result["truncated"] is truncated


def test_ac_mcp_9_second_create_replaces_the_previous_synthetic_database(tmp_path):
    store = SyntheticStore(tmp_path)
    store.create("local", (stored_table(((1, "old"),)),))
    store.create("local", (stored_table(((1, "new"),)),))

    result = store.query("local", 'SELECT value FROM "sample"')

    assert result["rows"] == [["new"]]
    assert sorted(path.name for path in (tmp_path / "synthetic").iterdir()) == ["local.sqlite"]


def test_ac_mcp_9_failed_write_keeps_previous_file_and_removes_temporary_file(tmp_path, monkeypatch):
    store = SyntheticStore(tmp_path)
    store.create("local", (stored_table(((1, "old"),)),))
    folder = tmp_path / "synthetic"
    before = file_snapshot(folder)
    real_connect = sqlite3.connect

    class FailedWriteConnection:
        def __init__(self, connection):
            self.connection = connection

        def execute(self, *args, **kwargs):
            return self.connection.execute(*args, **kwargs)

        def executemany(self, *_args, **_kwargs):
            raise sqlite3.OperationalError("forced write failure")

        def close(self):
            self.connection.close()

    def failed_connect(*args, **kwargs):
        return FailedWriteConnection(real_connect(*args, **kwargs))

    monkeypatch.setattr("tag_data_privacy.adapters.synthetic_store.sqlite3.connect", failed_connect)
    with pytest.raises(Denied) as caught:
        store.create("local", (stored_table(((2, "new"),)),))

    assert caught.value.code is ReasonCode.SYNTHETIC_QUERY_FAILED
    assert file_snapshot(folder) == before
    monkeypatch.undo()
    assert store.query("local", 'SELECT value FROM "sample"')["rows"] == [["old"]]


@pytest.mark.parametrize(
    "statement",
    [
        "INSERT INTO \"sample\" VALUES (4, 'x')",
        "UPDATE \"sample\" SET value = 'x'",
        'DELETE FROM "sample"',
        'DROP TABLE "sample"',
        "CREATE TEMP TABLE hidden (value TEXT)",
        "ATTACH DATABASE 'other.sqlite' AS other",
        "VACUUM INTO 'other.sqlite'",
        "PRAGMA table_info(sample)",
        "SELECT * FROM pragma_table_info('sample')",
        "BEGIN",
        "SELECT 1; SELECT 2",
        "SELECT ?",
        "SELECT load_extension('extension')",
    ],
)
def test_ac_mcp_9_queries_cannot_change_or_inspect_database_files(tmp_path, statement):
    store = SyntheticStore(tmp_path)
    store.create("local", (stored_table(((1, "one"),)),))
    folder = tmp_path / "synthetic"
    before = file_snapshot(folder)

    with pytest.raises(Denied) as caught:
        store.query("local", statement)

    assert caught.value.code is ReasonCode.SYNTHETIC_QUERY_FAILED
    assert file_snapshot(folder) == before


def test_ac_mcp_9_allows_select_joins_aggregates_ctes_windows_and_json_each(tmp_path):
    parent = SyntheticTable("parent", "dbo.parent", (("id", "INTEGER"),), ((1,), (2,)))
    child = SyntheticTable(
        "child",
        "dbo.child",
        (("parent_id", "INTEGER"), ("amount", "INTEGER")),
        ((1, 10), (1, 20), (2, 30)),
    )
    store = SyntheticStore(tmp_path)
    store.create("local", (parent, child))

    join = store.query("local", 'SELECT COUNT(*) FROM "child" JOIN "parent" ON id = parent_id')
    grouped = store.query("local", 'SELECT parent_id, SUM(amount) FROM "child" GROUP BY parent_id ORDER BY parent_id')
    cte = store.query("local", "WITH amounts AS (SELECT amount FROM child) SELECT SUM(amount) FROM amounts")
    window = store.query(
        "local",
        "SELECT amount, ROW_NUMBER() OVER (ORDER BY amount) AS position FROM child ORDER BY amount",
    )
    json_rows = store.query("local", "SELECT value FROM json_each('[1,2,3]')")

    assert join["rows"] == [[3]]
    assert grouped["rows"] == [[1, 30], [2, 30]]
    assert cte["rows"] == [[60]]
    assert window["rows"] == [[10, 1], [20, 2], [30, 3]]
    assert json_rows["rows"] == [[1], [2], [3]]


def test_ac_mcp_9_endless_recursive_query_times_out(tmp_path):
    store = SyntheticStore(tmp_path, query_timeout=0.01)
    store.create("local", (stored_table(((1, "one"),)),))

    with pytest.raises(Denied) as caught:
        store.query(
            "local",
            "WITH RECURSIVE numbers(value) AS "
            "(VALUES(1) UNION ALL SELECT value + 1 FROM numbers) SELECT SUM(value) FROM numbers",
        )

    assert caught.value.code is ReasonCode.SYNTHETIC_QUERY_FAILED
    assert caught.value.detail == "query timed out"


def test_ac_mcp_9_string_limit_and_no_result_sets_are_reported_safely(tmp_path):
    store = SyntheticStore(tmp_path)
    store.create("local", (stored_table(((1, "x"),)),))

    started = time_module.perf_counter()
    with pytest.raises(Denied) as too_large:
        store.query("local", "SELECT randomblob(900000000)")
    elapsed = time_module.perf_counter() - started
    for statement in ("", "-- comment only"):
        with pytest.raises(Denied) as no_result:
            store.query("local", statement)
        assert no_result.value.detail == "statement returns no result set"

    assert too_large.value.code is ReasonCode.SYNTHETIC_QUERY_FAILED
    assert elapsed < 1


def test_ac_mcp_9_blobs_and_infinite_numbers_are_json_safe(tmp_path):
    store = SyntheticStore(tmp_path)
    store.create("local", (stored_table(((1, "one"),)),))

    result = store.query("local", "SELECT 9e999 AS infinite, x'00ff' AS payload")

    assert result == {
        "columns": ["infinite", "payload"],
        "rows": [[None, "<blob: 2 bytes>"]],
        "truncated": False,
    }
    json.dumps(result, allow_nan=False)


def test_ac_mcp_9_rows_stop_before_the_json_character_budget(tmp_path):
    long_value = "x" * 70_000
    table = SyntheticTable(
        "long_values", "dbo.long_values", (("value", "TEXT"),), tuple((long_value,) for _ in range(5))
    )
    store = SyntheticStore(tmp_path)
    store.create("local", (table,))

    result = store.query("local", 'SELECT value FROM "long_values"', limit=10)

    assert result["truncated"] is True
    assert 0 < len(result["rows"]) < 5
    assert len(json.dumps(result["rows"], separators=(",", ":"))) < 200_000


def test_ac_mcp_9_sqlite_identifiers_are_quoted_and_collisions_are_queryable(tmp_path):
    tables = generate_synthetic(
        [
            detail(
                "dbo",
                "table with space",
                (
                    Column("space column", "nvarchar(20)", False, max_length=20),
                    Column('quote"column', "nvarchar(20)", False, max_length=20),
                    Column("order", "nvarchar(20)", False, max_length=20),
                ),
            ),
            detail("dbo", "a_b", (Column("value", "int", False),)),
            detail("dbo_a", "b", (Column("value", "int", False),)),
            detail("DBO", "TABLE WITH SPACE", (Column("value", "int", False),)),
            detail("dbo", 'table"quoted', (Column("value", "int", False),)),
        ],
        [],
        2,
        17,
    )
    store = SyntheticStore(tmp_path)
    store.create("local", tables)

    result = store.query(
        "local",
        'SELECT "space column", "quote""column", "order" FROM "dbo_table with space"',
    )
    table_names = [table.name for table in tables]
    collision = store.query("local", f'SELECT value FROM "{table_names[2]}"')
    quoted_name = table_names[4].replace('"', '""')
    quoted_table = store.query("local", f'SELECT value FROM "{quoted_name}"')

    assert len(result["rows"]) == 2
    assert table_names == [
        "dbo_table with space",
        "dbo_a_b",
        "dbo_a_b_2",
        "DBO_TABLE WITH SPACE_2",
        'dbo_table"quoted',
    ]
    assert len(collision["rows"]) == 2
    assert len(quoted_table["rows"]) == 2


def test_ac_mcp_9_failed_queries_do_not_create_or_change_other_files(tmp_path):
    store = SyntheticStore(tmp_path)
    store.create("local", (stored_table(((1, "one"),)),))
    other = tmp_path / "other.sqlite"
    connection = sqlite3.connect(other)
    connection.execute("CREATE TABLE safe (value TEXT)")
    connection.commit()
    connection.close()
    before_other = hashlib.sha256(other.read_bytes()).hexdigest()
    before_synthetic = file_snapshot(tmp_path / "synthetic")

    with pytest.raises(Denied):
        store.query("local", f"ATTACH DATABASE '{other.as_posix()}' AS outside")

    assert hashlib.sha256(other.read_bytes()).hexdigest() == before_other
    assert file_snapshot(tmp_path / "synthetic") == before_synthetic


def test_ac_mcp_9_replace_permission_error_keeps_database_and_reports_database_in_use(tmp_path, monkeypatch):
    store = SyntheticStore(tmp_path)
    store.create("local", (stored_table(((1, "old"),)),))
    folder = tmp_path / "synthetic"
    before = file_snapshot(folder)

    def denied_replace(_source, _destination):
        raise PermissionError("locked")

    monkeypatch.setattr("tag_data_privacy.adapters.synthetic_store.os.replace", denied_replace)
    with pytest.raises(Denied) as caught:
        store.create("local", (stored_table(((2, "new"),)),))

    assert str(caught.value) == "denied: synthetic_query_failed (database in use)"
    assert file_snapshot(folder) == before


def test_ac_mcp_9_empty_limit_and_long_sqlite_errors_are_bounded(tmp_path):
    store = SyntheticStore(tmp_path)
    store.create("local", (stored_table(((1, "one"),)),))

    empty = store.query("local", 'SELECT value FROM "sample" WHERE 0', limit=0)
    with pytest.raises(Denied) as caught:
        store.query("local", "SELECT * FROM " + "x" * 500)

    assert empty == {"columns": ["value"], "rows": [], "truncated": False}
    assert caught.value.code is ReasonCode.SYNTHETIC_QUERY_FAILED
    assert len(caught.value.detail or "") <= 300


def test_ac_mcp_9_service_rejects_invalid_table_and_row_limits_before_adapter_open(tmp_path):
    adapter_calls = []

    def adapter_factory(source):
        adapter_calls.append(source)
        raise AssertionError("invalid input must not open the source adapter")

    service = Service(
        local_config(max_tables=10, max_rows_per_table=1_000),
        audit=type("Audit", (), {"write": lambda *_args, **_kwargs: None})(),
        adapter_factory=adapter_factory,
        config_dir=tmp_path,
    )
    assert hasattr(service, "create_synthetic")

    cases = (
        ([], 1, "tables must have 1 to 10 items"),
        ([f"table_{index}" for index in range(11)], 1, "tables must have 1 to 10 items"),
        (["customers"], 0, "rows_per_table must be 1 to 1000"),
        (["customers"], 1_001, "rows_per_table must be 1 to 1000"),
    )
    for tables, rows_per_table, expected_detail in cases:
        with pytest.raises(Denied) as caught:
            service.create_synthetic("local", tables, rows_per_table=rows_per_table)
        assert caught.value.code is ReasonCode.INPUT_INVALID
        assert caught.value.detail == expected_detail
    assert adapter_calls == []


def test_ac_mcp_9_service_resolves_and_deduplicates_tables_after_describing(sqlite_database, tmp_path):
    service = Service(
        local_config(),
        audit=type("Audit", (), {"write": lambda *_args, **_kwargs: None})(),
        config_dir=tmp_path,
    )

    result = service.create_synthetic("local", ["customers", "main.customers", "orders"], rows_per_table=10, seed=17)

    assert result == {
        "database": "local",
        "tables": [
            {"name": "main_customers", "source_table": "main.customers", "rows": 10},
            {"name": "main_orders", "source_table": "main.orders", "rows": 10},
        ],
        "dialect": "sqlite",
    }
    assert service.query_synthetic("local", "SELECT COUNT(*) AS count FROM main_customers") == {
        "columns": ["count"],
        "rows": [[10]],
        "truncated": False,
    }


def test_ac_mcp_9_unknown_source_table_is_denied_by_metadata_resolution(sqlite_database, tmp_path):
    service = Service(
        local_config(),
        audit=type("Audit", (), {"write": lambda *_args, **_kwargs: None})(),
        config_dir=tmp_path,
    )

    with pytest.raises(Denied) as caught:
        service.create_synthetic("local", ["not_a_table"])

    assert caught.value.code is ReasonCode.UNKNOWN_TABLE


def test_ac_mcp_6_synthetic_canary_and_source_file_are_unchanged(sqlite_database, tmp_path, capfd):
    before_source = hashlib.sha256(sqlite_database.read_bytes()).hexdigest()
    service = Service(
        local_config(),
        audit=type("Audit", (), {"write": lambda *_args, **_kwargs: None})(),
        config_dir=tmp_path,
    )

    created = service.create_synthetic("local", ["customers", "orders", "v_orders"], rows_per_table=20, seed=17)
    responses = []
    for table in created["tables"]:
        escaped = table["name"].replace('"', '""')
        responses.append(service.query_synthetic("local", f'SELECT * FROM "{escaped}"'))
    responses.append(service.query_synthetic("local", "SELECT * FROM sqlite_master ORDER BY name"))
    captured = capfd.readouterr()

    assert "CANARY" not in json.dumps([created, *responses])
    assert str(tmp_path) not in json.dumps([created, *responses]) + captured.out + captured.err
    assert "CANARY" not in captured.out + captured.err
    assert hashlib.sha256(sqlite_database.read_bytes()).hexdigest() == before_source
