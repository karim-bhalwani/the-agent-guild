import re
import sqlite3
import time
from collections import defaultdict
from contextlib import contextmanager
from pathlib import Path
from typing import Callable, Generator, Literal, TypeVar

from tag_data_privacy.adapters.sqlite_authorizer import authorize_read_only
from tag_data_privacy.domain.errors import Denied, ReasonCode
from tag_data_privacy.domain.models import Column, ForeignKey, Index, QueryCheck, Table, TableDetail

_T = TypeVar("_T")
_MAX_QUERY_LENGTH = 20_000
_MAX_LENGTH_PATTERN = re.compile(r"\(\s*(\d+)\s*\)")
_MAX_LENGTH_TYPE_PATTERN = re.compile(r"CHAR|CLOB|TEXT|BINARY|BLOB", re.IGNORECASE)


class SqliteAdapter:
    def __init__(self, path: str | Path, check_timeout: float = 5.0) -> None:
        self.path = Path(path)
        self.check_timeout = check_timeout

    def list_tables(self, schema: str | None = None) -> list[Table]:
        if schema is not None and schema.casefold() != "main":
            return []

        def query(connection: sqlite3.Connection) -> list[Table]:
            rows = connection.execute(
                "SELECT name, type FROM sqlite_schema WHERE type IN (?, ?) ORDER BY name",
                ("table", "view"),
            ).fetchall()
            return [
                Table(schema="main", name=name, kind=kind, row_count=None)
                for name, kind in rows
                if not name.casefold().startswith("sqlite_")
            ]

        return self._catalog_call(query)

    def login_can_write(self) -> bool | None:
        """Always false: database files are opened read-only."""
        return False

    def describe_table(self, table: str) -> TableDetail:
        schema, name = self._split_table_name(table)

        def query(connection: sqlite3.Connection) -> TableDetail:
            table_info = self._table_info(connection, name)
            if table_info is None:
                raise Denied(ReasonCode.UNKNOWN_TABLE)
            stored_name, table_kind = table_info

            column_rows = connection.execute(
                'SELECT cid, name, type, "notnull", pk, hidden FROM pragma_table_xinfo(?, ?) ORDER BY cid',
                (stored_name, schema),
            ).fetchall()
            primary_key_rows = sorted(
                (
                    (primary_key_order, column_name)
                    for _, column_name, _, _, primary_key_order, _ in column_rows
                    if primary_key_order
                ),
                key=lambda item: item[0],
            )
            primary_key = tuple(column_name for _, column_name in primary_key_rows)
            columns = tuple(
                Column(
                    name=column_name,
                    type=declared_type,
                    nullable=not bool(not_null) and not bool(primary_key_order),
                    is_identity=(
                        len(primary_key) == 1 and primary_key_order == 1 and declared_type.strip().upper() == "INTEGER"
                    ),
                    is_computed=hidden in {2, 3},
                    max_length=self._max_length(declared_type),
                )
                for _, column_name, declared_type, not_null, primary_key_order, hidden in column_rows
            )

            indexes = self._indexes(connection, stored_name)
            return TableDetail(
                schema=schema,
                name=stored_name,
                kind=table_kind,
                columns=columns,
                primary_key=primary_key,
                indexes=indexes,
            )

        return self._catalog_call(query)

    def list_relationships(self, table: str) -> list[ForeignKey]:
        _, name = self._split_table_name(table)

        def query(connection: sqlite3.Connection) -> list[ForeignKey]:
            table_info = self._table_info(connection, name)
            if table_info is None:
                raise Denied(ReasonCode.UNKNOWN_TABLE)
            stored_name, _ = table_info

            table_names = [
                row[0]
                for row in connection.execute(
                    "SELECT name FROM sqlite_schema WHERE type = ? ORDER BY name",
                    ("table",),
                ).fetchall()
                if not row[0].casefold().startswith("sqlite_")
            ]
            relationships: list[ForeignKey] = []
            for source_name in table_names:
                foreign_keys = self._foreign_keys(connection, source_name)
                if source_name.casefold() == stored_name.casefold():
                    relationships.extend(
                        self._relationship_group(
                            connection,
                            source_name,
                            foreign_key_rows,
                            "outgoing",
                        )
                        for foreign_key_rows in foreign_keys
                    )
                relationships.extend(
                    self._relationship_group(
                        connection,
                        source_name,
                        foreign_key_rows,
                        "incoming",
                    )
                    for foreign_key_rows in foreign_keys
                    if foreign_key_rows[0][2].casefold() == stored_name.casefold()
                )
            return sorted(relationships, key=lambda fk: (fk.direction, fk.name))

        return self._catalog_call(query)

    def check_query(self, sql: str) -> QueryCheck:
        if len(sql) > _MAX_QUERY_LENGTH:
            raise Denied(ReasonCode.INPUT_TOO_LARGE)
        statement = sql.rstrip()
        while statement.endswith(";"):
            statement = statement[:-1].rstrip()

        schema_objects = self._read_schema_objects()
        try:
            connection = sqlite3.connect(":memory:")
        except sqlite3.Error as error:
            raise Denied(ReasonCode.METADATA_FAILED, "stage=connect, sqlstate=none") from error
        deadline = time.monotonic() + self.check_timeout
        connection.set_progress_handler(lambda: int(time.monotonic() >= deadline), 1_000)
        try:
            for object_type, name, create_sql in schema_objects:
                if name.casefold().startswith("sqlite_"):
                    continue
                try:
                    connection.execute(create_sql)
                except sqlite3.Error:
                    continue
            # Set after the schema is built, which needs CREATE.
            connection.set_authorizer(authorize_read_only)
            return self._check_in_memory(connection, statement, deadline)
        finally:
            connection.close()

    def _read_schema_objects(self) -> list[tuple[str, str, str]]:
        def query(connection: sqlite3.Connection) -> list[tuple[str, str, str]]:
            return connection.execute(
                "SELECT type, name, sql FROM sqlite_schema "
                "WHERE type IN (?, ?) AND sql IS NOT NULL "
                "ORDER BY CASE type WHEN ? THEN 0 ELSE 1 END, name",
                ("table", "view", "table"),
            ).fetchall()

        return self._catalog_call(query)

    def _check_in_memory(
        self,
        connection: sqlite3.Connection,
        statement: str,
        deadline: float,
    ) -> QueryCheck:
        try:
            connection.execute(f"EXPLAIN {statement}")
            cursor = connection.execute(f"SELECT * FROM (\n{statement}\n) LIMIT 0")
            try:
                columns = tuple(
                    Column(
                        name=description[0],
                        type=None,
                        nullable=None,
                    )
                    for description in cursor.description or ()
                )
                rows = cursor.fetchall()
            finally:
                cursor.close()
            if rows:
                raise AssertionError("SQLite metadata query returned rows")
            return QueryCheck(valid=True, columns=columns)
        except sqlite3.Error as error:
            if time.monotonic() >= deadline:
                return QueryCheck(valid=False, message="query check timed out")
            return self._invalid_query(error)

    @contextmanager
    def _open_connection(self) -> Generator[sqlite3.Connection, None, None]:
        uri = f"{self.path.resolve().as_uri()}?mode=ro"
        try:
            connection = sqlite3.connect(uri, uri=True)
        except sqlite3.Error as error:
            raise Denied(
                ReasonCode.METADATA_FAILED,
                "stage=connect, sqlstate=none",
            ) from error
        try:
            yield connection
        finally:
            connection.close()

    def _catalog_call(self, operation: Callable[[sqlite3.Connection], _T]) -> _T:
        with self._open_connection() as connection:
            try:
                return operation(connection)
            except Denied:
                raise
            except sqlite3.Error as error:
                raise Denied(
                    ReasonCode.METADATA_FAILED,
                    "stage=execute, sqlstate=none",
                ) from error

    @staticmethod
    def _split_table_name(table: str) -> tuple[str, str]:
        if "." in table:
            schema, name = table.split(".", maxsplit=1)
        else:
            schema, name = "main", table
        if schema.casefold() != "main" or not name or "." in name:
            raise Denied(ReasonCode.UNKNOWN_TABLE)
        return "main", name

    @staticmethod
    def _table_info(
        connection: sqlite3.Connection,
        name: str,
    ) -> tuple[str, Literal["table", "view"]] | None:
        row = connection.execute(
            "SELECT name, type FROM sqlite_schema WHERE name = ? COLLATE NOCASE AND type IN (?, ?)",
            (name, "table", "view"),
        ).fetchone()
        if row is None or row[0].casefold().startswith("sqlite_"):
            return None
        if row[1] == "table":
            return row[0], "table"
        if row[1] == "view":
            return row[0], "view"
        return None

    @staticmethod
    def _max_length(declared_type: str) -> int | None:
        if _MAX_LENGTH_TYPE_PATTERN.search(declared_type) is None:
            return None
        match = _MAX_LENGTH_PATTERN.search(declared_type)
        return int(match.group(1)) if match is not None else None

    def _indexes(self, connection: sqlite3.Connection, table: str) -> tuple[Index, ...]:
        index_rows = connection.execute(
            'SELECT name, "unique" FROM pragma_index_list(?, ?) ORDER BY name',
            (table, "main"),
        ).fetchall()
        indexes = []
        for index_name, unique in index_rows:
            if index_name.casefold().startswith("sqlite_"):
                continue
            column_rows = connection.execute(
                "SELECT seqno, name FROM pragma_index_info(?, ?) ORDER BY seqno",
                (index_name, "main"),
            ).fetchall()
            indexes.append(
                Index(
                    name=index_name,
                    columns=tuple(
                        column_name if column_name is not None else "<expression>" for _, column_name in column_rows
                    ),
                    unique=bool(unique),
                )
            )
        return tuple(indexes)

    def _foreign_keys(
        self,
        connection: sqlite3.Connection,
        table: str,
    ) -> list[list[tuple[int, int, str, str, str | None]]]:
        rows = connection.execute(
            'SELECT id, seq, "table", "from", "to" FROM pragma_foreign_key_list(?, ?) ORDER BY id, seq',
            (table, "main"),
        ).fetchall()
        groups: dict[int, list[tuple[int, int, str, str, str | None]]] = defaultdict(list)
        for foreign_key_id, sequence, parent_table, source_column, target_column in rows:
            groups[foreign_key_id].append((foreign_key_id, sequence, parent_table, source_column, target_column))
        return [groups[key] for key in sorted(groups)]

    def _relationship_group(
        self,
        connection: sqlite3.Connection,
        source_table: str,
        rows: list[tuple[int, int, str, str, str | None]],
        direction: Literal["outgoing", "incoming"],
    ) -> ForeignKey:
        foreign_key_id = rows[0][0]
        parent_table = rows[0][2]
        sorted_rows = sorted(rows, key=lambda row: row[1])
        if any(row[4] is None for row in sorted_rows):
            target_columns = self._primary_key(connection, parent_table)
            if len(target_columns) < len(sorted_rows):
                references_columns = ()
            else:
                references_columns = tuple(
                    row[4] if row[4] is not None else target_columns[row[1]] for row in sorted_rows
                )
        else:
            references_columns = tuple(row[4] for row in sorted_rows if row[4] is not None)
        return ForeignKey(
            name=f"fk_{source_table}_{foreign_key_id}",
            table=f"main.{source_table}",
            columns=tuple(row[3] for row in sorted_rows),
            references_table=f"main.{parent_table}",
            references_columns=references_columns,
            direction=direction,
        )

    @staticmethod
    def _primary_key(connection: sqlite3.Connection, table: str) -> tuple[str, ...]:
        rows = connection.execute(
            "SELECT name, pk FROM pragma_table_xinfo(?, ?) WHERE pk > 0 ORDER BY pk",
            (table, "main"),
        ).fetchall()
        return tuple(name for name, _ in rows)

    @staticmethod
    def _invalid_query(error: sqlite3.Error) -> QueryCheck:
        return QueryCheck(
            valid=False,
            error_number=getattr(error, "sqlite_errorcode", None),
            sqlstate=None,
            message=str(error)[:300],
        )
