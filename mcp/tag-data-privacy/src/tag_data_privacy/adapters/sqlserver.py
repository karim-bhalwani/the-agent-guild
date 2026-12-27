import re
from collections import defaultdict
from collections.abc import Callable
from typing import Any, Literal

from tag_data_privacy.domain.errors import Denied, ReasonCode
from tag_data_privacy.domain.models import Column, ForeignKey, Index, QueryCheck, Table, TableDetail

LIST_TABLES_SQL = """
SELECT s.name, o.name,
       CASE WHEN o.type = 'U' THEN 'table' ELSE 'view' END,
       CASE WHEN o.type = 'U' THEN p.row_count ELSE NULL END
FROM sys.objects AS o
JOIN sys.schemas AS s ON s.schema_id = o.schema_id
LEFT JOIN (
    SELECT object_id, SUM(rows) AS row_count
    FROM sys.partitions
    WHERE index_id IN (0, 1)
    GROUP BY object_id
) AS p ON p.object_id = o.object_id
WHERE o.type IN ('U', 'V')
  AND o.is_ms_shipped = 0
  AND (CAST(? AS nvarchar(128)) IS NULL OR s.name = ?)
ORDER BY s.name, o.name
"""

DESCRIBE_TABLE_SQL = """
SELECT s.name, o.name, CASE WHEN o.type = 'U' THEN 'table' ELSE 'view' END,
       c.name, COALESCE(TYPE_NAME(t.system_type_id), t.name), c.max_length, c.precision, c.scale, c.is_nullable,
       c.is_identity, c.is_computed,
       (SELECT MIN(ic.key_ordinal)
        FROM sys.indexes AS i
        JOIN sys.index_columns AS ic ON ic.object_id = i.object_id
                                    AND ic.index_id = i.index_id
        WHERE i.object_id = o.object_id
          AND i.is_primary_key = 1
          AND ic.column_id = c.column_id
          AND ic.key_ordinal > 0) AS primary_key_order
FROM sys.objects AS o
JOIN sys.schemas AS s ON s.schema_id = o.schema_id
JOIN sys.columns AS c ON c.object_id = o.object_id
JOIN sys.types AS t ON t.user_type_id = c.user_type_id
WHERE o.type IN ('U', 'V')
  AND o.is_ms_shipped = 0
  AND s.name = ?
  AND o.name = ?
ORDER BY c.column_id
"""

INDEX_COLUMNS_SQL = """
SELECT i.name, i.is_unique, c.name, ic.key_ordinal, ic.is_included_column
FROM sys.objects AS o
JOIN sys.schemas AS s ON s.schema_id = o.schema_id
JOIN sys.indexes AS i ON i.object_id = o.object_id
JOIN sys.index_columns AS ic ON ic.object_id = i.object_id
                           AND ic.index_id = i.index_id
LEFT JOIN sys.columns AS c ON c.object_id = ic.object_id
                          AND c.column_id = ic.column_id
WHERE o.type IN ('U', 'V')
  AND o.is_ms_shipped = 0
  AND i.type > 0
  AND s.name = ?
  AND o.name = ?
ORDER BY i.index_id, ic.key_ordinal, ic.index_column_id
"""

LIST_RELATIONSHIPS_SQL = """
WITH requested_table AS (
    SELECT o.object_id
    FROM sys.objects AS o
    JOIN sys.schemas AS s ON s.schema_id = o.schema_id
    WHERE o.type IN ('U', 'V')
      AND o.is_ms_shipped = 0
      AND s.name = ?
      AND o.name = ?
),
relationships AS (
    SELECT fk.name,
           'outgoing' AS direction,
           CONCAT(ps.name, '.', po.name) AS table_name,
           CONCAT(rs.name, '.', ro.name) AS references_table,
           pc.name AS column_name,
           rc.name AS references_column,
           fkc.constraint_column_id
    FROM requested_table AS target
    LEFT JOIN sys.foreign_keys AS fk ON fk.parent_object_id = target.object_id
    LEFT JOIN sys.foreign_key_columns AS fkc ON fkc.constraint_object_id = fk.object_id
    LEFT JOIN sys.objects AS po ON po.object_id = fk.parent_object_id
    LEFT JOIN sys.schemas AS ps ON ps.schema_id = po.schema_id
    LEFT JOIN sys.columns AS pc ON pc.object_id = po.object_id
                               AND pc.column_id = fkc.parent_column_id
    LEFT JOIN sys.objects AS ro ON ro.object_id = fk.referenced_object_id
    LEFT JOIN sys.schemas AS rs ON rs.schema_id = ro.schema_id
    LEFT JOIN sys.columns AS rc ON rc.object_id = ro.object_id
                               AND rc.column_id = fkc.referenced_column_id

    UNION ALL

    SELECT fk.name,
           'incoming' AS direction,
           CONCAT(ps.name, '.', po.name) AS table_name,
           CONCAT(rs.name, '.', ro.name) AS references_table,
           pc.name AS column_name,
           rc.name AS references_column,
           fkc.constraint_column_id
    FROM requested_table AS target
    LEFT JOIN sys.foreign_keys AS fk ON fk.referenced_object_id = target.object_id
    LEFT JOIN sys.foreign_key_columns AS fkc ON fkc.constraint_object_id = fk.object_id
    LEFT JOIN sys.objects AS po ON po.object_id = fk.parent_object_id
    LEFT JOIN sys.schemas AS ps ON ps.schema_id = po.schema_id
    LEFT JOIN sys.columns AS pc ON pc.object_id = po.object_id
                               AND pc.column_id = fkc.parent_column_id
    LEFT JOIN sys.objects AS ro ON ro.object_id = fk.referenced_object_id
    LEFT JOIN sys.schemas AS rs ON rs.schema_id = ro.schema_id
    LEFT JOIN sys.columns AS rc ON rc.object_id = ro.object_id
                               AND rc.column_id = fkc.referenced_column_id
)
SELECT name, direction, table_name, references_table, column_name,
       references_column, constraint_column_id
FROM relationships
ORDER BY name, direction, constraint_column_id
"""

# Effective permissions on the whole database, so role membership counts too. A write permission on a
# single table does not show here.
LOGIN_CAN_WRITE_SQL = """
SELECT CASE WHEN HAS_PERMS_BY_NAME(DB_NAME(), 'DATABASE', 'INSERT') = 1
              OR HAS_PERMS_BY_NAME(DB_NAME(), 'DATABASE', 'UPDATE') = 1
              OR HAS_PERMS_BY_NAME(DB_NAME(), 'DATABASE', 'DELETE') = 1
              OR HAS_PERMS_BY_NAME(DB_NAME(), 'DATABASE', 'ALTER') = 1
            THEN 1 ELSE 0 END
"""

CHECK_QUERY_SQL = "EXEC sys.sp_describe_first_result_set @tsql = ?"
_MAX_QUERY_LENGTH = 20_000
_SQLSTATE_PATTERN = re.compile(r"^[A-Za-z0-9]{5}$")
_FIRST_ERROR_PATTERN = re.compile(r"; \[[A-Za-z0-9]{5}\]")
_NATIVE_ERROR_PATTERN = re.compile(r"\((\d+)\)(?:\s*\(SQL[A-Za-z0-9_]*\))?\s*$")
_DRIVER_PREFIX_PATTERN = re.compile(r"^(?:\s*\[[^\]]*\])+\s*")
_TEXT_TYPES = {"char", "nchar", "varchar", "nvarchar"}
_LARGE_TEXT_TYPES = {"text", "ntext"}
_BINARY_TYPES = {"binary", "varbinary"}
_LARGE_BINARY_TYPES = {"image"}


class SqlServerAdapter:
    def __init__(
        self,
        connection_string: str,
        connect: Callable[..., Any] | None = None,
    ) -> None:
        self.connection_string = connection_string
        self._connect_function = connect

    def list_tables(self, schema: str | None = None) -> list[Table]:
        connection = self._open_connection()
        try:
            rows, _ = self._catalog_rows(connection, LIST_TABLES_SQL, (schema, schema))
            return [Table(row[0], row[1], row[2], row[3]) for row in rows]
        finally:
            connection.close()

    def login_can_write(self) -> bool | None:
        """Whether the login may change data anywhere in the database, or None when that is not known."""
        try:
            connection = self._open_connection()
            try:
                rows, _ = self._catalog_rows(connection, LOGIN_CAN_WRITE_SQL, ())
                return bool(rows[0][0]) if rows else None
            finally:
                connection.close()
        except Denied:
            return None

    def describe_table(self, table: str) -> TableDetail:
        schema, name = self._split_table(table)
        connection = self._open_connection()
        try:
            rows, _ = self._catalog_rows(connection, DESCRIBE_TABLE_SQL, (schema, name))
            if not rows:
                raise Denied(ReasonCode.UNKNOWN_TABLE)

            stored_schema = rows[0][0]
            stored_name = rows[0][1]
            kind = rows[0][2]
            columns: list[Column] = []
            primary_key_columns: list[tuple[int, str]] = []
            for row in rows:
                column_name = row[3]
                display_type, max_length = self._column_type(row[4], row[5], row[6], row[7])
                columns.append(
                    Column(
                        name=column_name,
                        type=display_type,
                        nullable=bool(row[8]),
                        is_identity=bool(row[9]),
                        is_computed=bool(row[10]),
                        max_length=max_length,
                    )
                )
                if row[11] is not None:
                    primary_key_columns.append((row[11], column_name))

            index_rows, _ = self._catalog_rows(connection, INDEX_COLUMNS_SQL, (schema, name))
            grouped_indexes: dict[str, tuple[bool, list[tuple[int, str]]]] = {}
            for index_name, unique, column_name, key_ordinal, included in index_rows:
                if included or not key_ordinal or column_name is None:
                    continue
                if index_name not in grouped_indexes:
                    grouped_indexes[index_name] = (bool(unique), [])
                grouped_indexes[index_name][1].append((key_ordinal, column_name))

            indexes = tuple(
                Index(
                    index_name,
                    tuple(column for _, column in sorted(index_columns)),
                    unique,
                )
                for index_name, (unique, index_columns) in grouped_indexes.items()
            )
            primary_key = tuple(column for _, column in sorted(primary_key_columns))
            return TableDetail(stored_schema, stored_name, kind, tuple(columns), primary_key, indexes)
        finally:
            connection.close()

    def list_relationships(self, table: str) -> list[ForeignKey]:
        schema, name = self._split_table(table)
        connection = self._open_connection()
        try:
            rows, _ = self._catalog_rows(connection, LIST_RELATIONSHIPS_SQL, (schema, name))
            if not rows:
                raise Denied(ReasonCode.UNKNOWN_TABLE)

            grouped: dict[
                tuple[str, Literal["outgoing", "incoming"], str, str],
                list[tuple[int, str, str]],
            ] = defaultdict(list)
            for constraint_name, direction, child_table, references_table, column, references_column, order in rows:
                if constraint_name is not None:
                    if direction == "outgoing":
                        direction_value: Literal["outgoing", "incoming"] = "outgoing"
                    elif direction == "incoming":
                        direction_value = "incoming"
                    else:
                        raise Denied(ReasonCode.METADATA_FAILED, "stage=fetch, sqlstate=none") from None
                    grouped[(constraint_name, direction_value, child_table, references_table)].append(
                        (order, column, references_column)
                    )
            return [
                ForeignKey(
                    name=constraint_name,
                    table=child_table,
                    columns=tuple(column for _, column, _ in sorted(columns)),
                    references_table=references_table,
                    references_columns=tuple(reference for _, _, reference in sorted(columns)),
                    direction=direction,
                )
                for (constraint_name, direction, child_table, references_table), columns in grouped.items()
            ]
        finally:
            connection.close()

    def check_query(self, sql: str) -> QueryCheck:
        if len(sql) > _MAX_QUERY_LENGTH:
            raise Denied(ReasonCode.INPUT_TOO_LARGE)
        connection = self._open_connection()
        try:
            try:
                cursor = connection.cursor()
            except Exception as error:
                state = _sqlstate(error)
                if state is None or state.startswith("08") or state in {"HYT00", "HYT01"}:
                    raise _metadata_failure("execute", error) from None
                return _query_error(error, state)
            try:
                try:
                    cursor.execute(CHECK_QUERY_SQL, sql)
                except Exception as error:
                    state = _sqlstate(error)
                    if state is None or state.startswith("08") or state in {"HYT00", "HYT01"}:
                        raise _metadata_failure("execute", error) from None
                    return _query_error(error, state)

                if cursor.description is None:
                    return QueryCheck(valid=False, message="statement returns no result set")
                try:
                    rows = cursor.fetchall()
                except Exception as error:
                    state = _sqlstate(error)
                    if state is None or state.startswith("08") or state in {"HYT00", "HYT01"}:
                        raise _metadata_failure("execute", error) from None
                    return _query_error(error, state)

                if not rows:
                    return QueryCheck(valid=False, message="statement returns no result set")
                positions = {column[0]: position for position, column in enumerate(cursor.description)}
                required = {"column_ordinal", "name", "system_type_name", "is_nullable", "is_hidden"}
                if not required.issubset(positions):
                    return QueryCheck(valid=False, message="statement returns no result set")

                visible_rows = [row for row in rows if not row[positions["is_hidden"]]]
                visible_rows.sort(key=lambda row: row[positions["column_ordinal"]])
                columns = tuple(
                    Column(
                        name=row[positions["name"]],
                        type=row[positions["system_type_name"]],
                        nullable=bool(row[positions["is_nullable"]]),
                    )
                    for row in visible_rows
                )
                return QueryCheck(valid=True, columns=columns)
            finally:
                cursor.close()
        finally:
            connection.close()

    def _open_connection(self) -> Any:
        connection: Any | None = None
        try:
            if self._connect_function is None:
                import pyodbc

                connect = pyodbc.connect
            else:
                connect = self._connect_function
            connection = connect(self.connection_string, timeout=30, autocommit=True)
            connection.timeout = 30
            return connection
        except Exception as error:
            if connection is not None:
                try:
                    connection.close()
                except Exception:
                    raise _metadata_failure("connect", error) from None
            raise _metadata_failure("connect", error) from None

    @staticmethod
    def _catalog_rows(
        connection: Any,
        statement: str,
        params: tuple[Any, ...],
    ) -> tuple[list[tuple[Any, ...]], tuple[Any, ...] | None]:
        try:
            cursor = connection.cursor()
        except Exception as error:
            raise _metadata_failure("execute", error) from None
        try:
            try:
                cursor.execute(statement, params)
            except Exception as error:
                raise _metadata_failure("execute", error) from None
            try:
                return cursor.fetchall(), cursor.description
            except Exception as error:
                raise _metadata_failure("fetch", error) from None
        finally:
            cursor.close()

    @staticmethod
    def _split_table(table: str) -> tuple[str, str]:
        if "." in table:
            schema, name = table.split(".", maxsplit=1)
            return schema, name
        return "dbo", table

    @staticmethod
    def _column_type(
        type_name: str,
        max_length: int | None,
        precision: int,
        scale: int,
    ) -> tuple[str, int | None]:
        folded_type = type_name.casefold()
        if folded_type in _TEXT_TYPES:
            if max_length == -1:
                return f"{type_name}(max)", None
            if max_length is None:
                return type_name, None
            length = max_length // 2 if folded_type in {"nchar", "nvarchar"} else max_length
            return f"{type_name}({length})", length
        if folded_type in _LARGE_TEXT_TYPES | _LARGE_BINARY_TYPES:
            return type_name, None
        if folded_type in _BINARY_TYPES:
            display_type = f"{type_name}(max)" if max_length == -1 else f"{type_name}({max_length})"
            return display_type, None
        if folded_type in {"decimal", "numeric"}:
            return f"{type_name}({precision},{scale})", None
        return type_name, None


def _sqlstate(error: Exception) -> str | None:
    args = _exception_args(error)
    state = args[0] if args and isinstance(args[0], str) else None
    return state if state is not None and _SQLSTATE_PATTERN.fullmatch(state) else None


def _query_error(error: Exception, sqlstate: str | None) -> QueryCheck:
    args = _exception_args(error)
    message = args[1] if len(args) > 1 and isinstance(args[1], str) else ""
    message = _FIRST_ERROR_PATTERN.split(message, maxsplit=1)[0]
    native_match = _NATIVE_ERROR_PATTERN.search(message)
    error_number = int(native_match.group(1)) if native_match is not None else None
    if native_match is not None:
        message = message[: native_match.start()]
    message = _DRIVER_PREFIX_PATTERN.sub("", message, count=1).strip()
    return QueryCheck(
        valid=False,
        error_number=error_number,
        sqlstate=sqlstate,
        message=message[:300],
    )


def _metadata_failure(stage: str, error: Exception) -> Denied:
    state = _sqlstate(error)
    number = _query_error(error, state).error_number
    detail = f"stage={stage}, sqlstate={state or 'none'}"
    if number is not None:
        detail += f", error={number}"
    return Denied(ReasonCode.METADATA_FAILED, detail)


def _exception_args(error: Exception) -> tuple[Any, ...]:
    args = getattr(error, "args", ())
    return args if isinstance(args, tuple) else ()
