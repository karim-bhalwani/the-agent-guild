import random
import re
import uuid
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta
from typing import TypeAlias

from tag_data_privacy.domain.models import Column, ForeignKey, TableDetail

SyntheticValue: TypeAlias = str | int | float | None
_TYPE_ARGUMENTS = re.compile(r"\(\s*(\d+)\s*(?:,\s*(\d+)\s*)?\)")
_INTEGER_TYPES = {"tinyint", "smallint", "int", "bigint"}
_DECIMAL_TYPES = {"decimal", "numeric"}
_REAL_TYPES = {"money", "smallmoney", "float", "real", "double"}
_DATE_TYPES = {"date"}
_DATETIME_TYPES = {"datetime", "datetime2", "smalldatetime", "datetimeoffset", "timestamp"}
_STRING_TYPES = {"char", "nchar", "varchar", "nvarchar", "text", "ntext"}
_SQLITE_TYPES = {
    "INTEGER": {"bit", "boolean", "tinyint", "smallint", "int", "bigint"},
    "REAL": {"decimal", "numeric", "money", "smallmoney", "float", "real", "double"},
}


@dataclass(frozen=True)
class SyntheticTable:
    """A generated SQLite table and its metadata-only synthetic rows."""

    name: str
    source_table: str
    columns: tuple[tuple[str, str], ...]
    rows: tuple[tuple[SyntheticValue, ...], ...]


def generate_synthetic(
    tables: Sequence[TableDetail],
    outgoing_foreign_keys: Sequence[ForeignKey],
    rows_per_table: int,
    seed: int,
) -> tuple[SyntheticTable, ...]:
    """Generate deterministic synthetic tables using metadata only.

    Args:
        tables: Source table metadata in request order.
        outgoing_foreign_keys: Outgoing relationships for the requested tables.
        rows_per_table: Number of fake rows to generate for each table.
        seed: Seed incorporated into each table's independent random generator.

    Returns:
        Generated tables in request order with their columns and synthetic rows.
    """
    generated_names: set[str] = set()
    generated: list[SyntheticTable] = []
    key_columns: dict[str, set[str]] = {}
    table_random: dict[str, random.Random] = {}
    rows_by_table: dict[str, list[list[SyntheticValue]]] = {}
    details_by_table: dict[str, TableDetail] = {}

    for table in tables:
        source_table = f"{table.schema}.{table.name}"
        source_key = source_table
        details_by_table[source_key] = table
        rng = random.Random(f"{seed}:{source_table}")
        table_random[source_key] = rng
        table_name = _unique_name(f"{table.schema}_{table.name}", generated_names)
        used_columns: set[str] = set()
        output_columns: list[tuple[str, str]] = []
        keys = {name.casefold() for name in table.primary_key}
        keys.update(column.name.casefold() for column in table.columns if column.is_identity)
        keys.update(index.columns[0].casefold() for index in table.indexes if index.unique and len(index.columns) == 1)
        key_columns[source_key] = keys

        for column in table.columns:
            output_name = _unique_name(column.name, used_columns)
            output_columns.append((output_name, _sqlite_type(column.type)))

        output_rows: list[list[SyntheticValue]] = []
        for row_number in range(1, rows_per_table + 1):
            output_row: list[SyntheticValue] = []
            for column in table.columns:
                is_key = column.name.casefold() in keys
                if is_key:
                    value = _key_value(column, row_number, rng)
                elif column.nullable is True and rng.random() < 0.1:
                    value = None
                else:
                    value = _random_value(column, row_number, rng)
                output_row.append(value)
            output_rows.append(output_row)

        rows_by_table[source_key] = output_rows
        generated.append(
            SyntheticTable(
                name=table_name,
                source_table=source_table,
                columns=tuple(output_columns),
                rows=tuple(tuple(row) for row in output_rows),
            )
        )

    processing_order = _parent_first_order(tables, outgoing_foreign_keys)
    generated_by_source = {table.source_table: table for table in generated}
    for child_key in processing_order:
        child_detail = details_by_table[child_key]
        child_column_indexes = {column.name.casefold(): index for index, column in enumerate(child_detail.columns)}
        handled_columns: set[str] = set()
        child_relationships = sorted(
            (
                foreign_key
                for foreign_key in outgoing_foreign_keys
                if foreign_key.direction == "outgoing"
                and _matching_table_key(foreign_key.table, details_by_table) == child_key
            ),
            key=lambda foreign_key: (foreign_key.name.casefold(), foreign_key.name),
        )
        for foreign_key in child_relationships:
            foreign_columns = tuple(column.casefold() for column in foreign_key.columns)
            if any(column in handled_columns for column in foreign_columns):
                continue
            if any(column not in child_column_indexes for column in foreign_columns):
                continue
            parent_key = _matching_table_key(foreign_key.references_table, details_by_table)
            parent_detail = details_by_table.get(parent_key)
            parent = generated_by_source.get(parent_key)
            parent_column_indexes = (
                {column.name.casefold(): index for index, column in enumerate(parent_detail.columns)}
                if parent_detail is not None
                else {}
            )
            if parent is not None and any(
                column.casefold() not in parent_column_indexes for column in foreign_key.references_columns
            ):
                continue

            child_indexes = tuple(child_column_indexes[column] for column in foreign_columns)
            child_columns_detail = tuple(child_detail.columns[index] for index in child_indexes)
            nullable_group = all(column.nullable is True for column in child_columns_detail) and not any(
                column in key_columns[child_key] for column in foreign_columns
            )
            primary_key = tuple(column.casefold() for column in child_detail.primary_key)
            is_primary_key_foreign_key = foreign_columns == primary_key

            for row_number, child_row in enumerate(rows_by_table[child_key]):
                if nullable_group and table_random[child_key].random() < 0.1:
                    for column_index in child_indexes:
                        child_row[column_index] = None
                    continue

                if parent is not None and parent_detail is not None:
                    parent_indexes = tuple(
                        parent_column_indexes[column.casefold()] for column in foreign_key.references_columns
                    )
                    parent_row_number = (
                        row_number if is_primary_key_foreign_key else table_random[child_key].randrange(rows_per_table)
                    )
                    parent_row = rows_by_table[parent_key][parent_row_number]
                    for child_index, parent_index in zip(child_indexes, parent_indexes, strict=True):
                        child_row[child_index] = parent_row[parent_index]
                else:
                    for child_index, column in zip(child_indexes, child_columns_detail, strict=True):
                        if (
                            _base_type(column.type).find("int") >= 0
                            and column.name.casefold() not in key_columns[child_key]
                        ):
                            child_row[child_index] = table_random[child_key].randint(1, rows_per_table)
            handled_columns.update(foreign_columns)

    return tuple(
        SyntheticTable(
            name=table.name,
            source_table=table.source_table,
            columns=table.columns,
            rows=tuple(tuple(row) for row in rows_by_table[table.source_table]),
        )
        for table in generated
    )


def _parent_first_order(tables: Sequence[TableDetail], foreign_keys: Sequence[ForeignKey]) -> list[str]:
    table_keys = [f"{table.schema}.{table.name}" for table in tables]
    requested = set(table_keys)
    dependencies: dict[str, list[str]] = {key: [] for key in table_keys}
    for foreign_key in foreign_keys:
        child_key = _matching_table_key(foreign_key.table, {key: None for key in table_keys})
        parent_key = _matching_table_key(foreign_key.references_table, {key: None for key in table_keys})
        if (
            foreign_key.direction == "outgoing"
            and child_key in requested
            and parent_key in requested
            and parent_key != child_key
            and parent_key not in dependencies[child_key]
        ):
            dependencies[child_key].append(parent_key)

    order: list[str] = []
    remaining = set(table_keys)
    while remaining:
        ready = [
            table_key
            for table_key in table_keys
            if table_key in remaining and not any(parent in remaining for parent in dependencies[table_key])
        ]
        if not ready:
            ready = [table_key for table_key in table_keys if table_key in remaining][:1]
        for table_key in ready:
            remaining.remove(table_key)
            order.append(table_key)
    return order


def _matching_table_key(table_name: str, tables: Mapping[str, object]) -> str:
    if table_name in tables:
        return table_name
    matches = [name for name in tables if name.casefold() == table_name.casefold()]
    return matches[0] if len(matches) == 1 else table_name


def _sqlite_type(type_name: str | None) -> str:
    base_type = _base_type(type_name)
    for sqlite_type, source_types in _SQLITE_TYPES.items():
        if base_type in source_types or (sqlite_type == "INTEGER" and "int" in base_type):
            return sqlite_type
    return "TEXT"


def _base_type(type_name: str | None) -> str:
    if not type_name:
        return ""
    return type_name.split("(", maxsplit=1)[0].strip().casefold()


def _key_value(column: Column, row_number: int, rng: random.Random) -> SyntheticValue:
    base_type = _base_type(column.type)
    if base_type in _INTEGER_TYPES or "int" in base_type:
        return row_number
    if base_type in _DECIMAL_TYPES or base_type in _REAL_TYPES:
        return float(row_number)
    if base_type not in {
        "uniqueidentifier",
        "date",
        "datetime",
        "datetime2",
        "smalldatetime",
        "datetimeoffset",
        "time",
        "timestamp",
        "bit",
        "boolean",
    }:
        return _string_value(column, row_number)
    return _random_value(column, row_number, rng)


def _random_value(column: Column, row_number: int, rng: random.Random) -> SyntheticValue:
    base_type = _base_type(column.type)
    if base_type in {"bit", "boolean"}:
        return rng.randint(0, 1)
    if base_type in _INTEGER_TYPES or "int" in base_type:
        return rng.randint(0, 255 if base_type == "tinyint" else 1_000)
    if base_type in _DECIMAL_TYPES:
        precision, scale = _decimal_arguments(column.type)
        upper_bound = min(10_000, 10 ** max(precision - scale, 0) - 10 ** (-scale))
        return round(rng.random() * max(upper_bound, 0), min(2, scale))
    if base_type in _REAL_TYPES:
        return round(rng.random() * 10_000, 2)
    if base_type in _DATE_TYPES:
        return (date(2020, 1, 1) + timedelta(days=rng.randint(0, 2_000))).isoformat()
    if base_type in _DATETIME_TYPES:
        day = date(2020, 1, 1) + timedelta(days=rng.randint(0, 2_000))
        clock = time(rng.randrange(24), rng.randrange(60), rng.randrange(60))
        value = datetime.combine(day, clock).strftime("%Y-%m-%d %H:%M:%S")
        return f"{value} +00:00" if base_type == "datetimeoffset" else value
    if base_type == "time":
        return time(rng.randrange(24), rng.randrange(60), rng.randrange(60)).strftime("%H:%M:%S")
    if base_type == "uniqueidentifier":
        return str(uuid.UUID(int=rng.getrandbits(128)))
    return _string_value(column, rng.randint(1, 20))


def _decimal_arguments(type_name: str | None) -> tuple[int, int]:
    if type_name is None:
        return 18, 0
    match = _TYPE_ARGUMENTS.search(type_name)
    if match is None:
        return 18, 0
    precision = int(match.group(1))
    scale = int(match.group(2) or 0)
    return precision, scale


def _string_value(column: Column, number: int) -> str:
    value = f"{column.name}_{number}"
    max_length = column.max_length
    if max_length is None and _base_type(column.type) in _STRING_TYPES and column.type is not None:
        match = _TYPE_ARGUMENTS.search(column.type)
        if match is not None:
            max_length = int(match.group(1))
    if max_length is None or len(value) <= max_length:
        return value
    alphabet = "0123456789abcdefghijklmnopqrstuvwxyz"
    capacity = 36**max_length
    number %= capacity
    digits = ""
    while number:
        number, remainder = divmod(number, 36)
        digits = alphabet[remainder] + digits
    return digits.rjust(max_length, "0")


def _unique_name(name: str, used_names: set[str]) -> str:
    candidate = name
    suffix = 2
    while candidate.casefold() in used_names:
        candidate = f"{name}_{suffix}"
        suffix += 1
    used_names.add(candidate.casefold())
    return candidate
