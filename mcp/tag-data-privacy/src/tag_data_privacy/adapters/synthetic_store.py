import json
import math
import os
import sqlite3
import tempfile
import threading
import time
from pathlib import Path
from typing import Any

from tag_data_privacy.adapters.sqlite_authorizer import authorize_read_only
from tag_data_privacy.domain.errors import Denied, ReasonCode
from tag_data_privacy.domain.synthetic import SyntheticTable

_STORE_LOCK = threading.RLock()
_MAX_QUERY_ROWS = 1_000
_MAX_JSON_ROW_CHARACTERS = 200_000
_MAX_SQLITE_VALUE_LENGTH = 100_000


class SyntheticStore:
    """Atomically stores and safely queries generated SQLite data."""

    def __init__(self, config_dir: Path, query_timeout: float = 10.0) -> None:
        self.config_dir = config_dir
        self.query_timeout = query_timeout

    def create(self, source: str, tables: tuple[SyntheticTable, ...]) -> None:
        """Replace one source's SQLite database with generated tables."""
        folder = self.config_dir / "synthetic"
        with _STORE_LOCK:
            folder.mkdir(parents=True, exist_ok=True)
            temporary_path: Path | None = None
            try:
                with tempfile.NamedTemporaryFile(
                    prefix=f".{source}-",
                    suffix=".tmp",
                    dir=folder,
                    delete=False,
                ) as temporary_file:
                    temporary_path = Path(temporary_file.name)

                connection = sqlite3.connect(temporary_path)
                try:
                    for table in tables:
                        columns = ", ".join(
                            f"{_quote_identifier(name)} {sqlite_type}" for name, sqlite_type in table.columns
                        )
                        connection.execute(f"CREATE TABLE {_quote_identifier(table.name)} ({columns})")
                        placeholders = ", ".join("?" for _ in table.columns)
                        connection.executemany(
                            f"INSERT INTO {_quote_identifier(table.name)} VALUES ({placeholders})",
                            table.rows,
                        )
                    connection.commit()
                finally:
                    connection.close()

                try:
                    os.replace(temporary_path, folder / f"{source}.sqlite")
                except PermissionError:
                    raise Denied(ReasonCode.SYNTHETIC_QUERY_FAILED, "database in use") from None
            except sqlite3.Error as error:
                raise _query_failure(error) from None
            finally:
                if temporary_path is not None:
                    temporary_path.unlink(missing_ok=True)

    def query(self, source: str, sql: str, limit: int = 100) -> dict[str, Any]:
        """Run one read-only, resource-bounded query against synthetic data."""
        path = self.config_dir / "synthetic" / f"{source}.sqlite"
        with _STORE_LOCK:
            path.parent.mkdir(parents=True, exist_ok=True)
            if not path.is_file():
                raise Denied(ReasonCode.SYNTHETIC_NOT_FOUND)

            try:
                connection = sqlite3.connect(f"{path.resolve().as_uri()}?mode=ro", uri=True)
            except sqlite3.Error as error:
                raise _query_failure(error) from None

            try:
                connection.setlimit(sqlite3.SQLITE_LIMIT_LENGTH, _MAX_SQLITE_VALUE_LENGTH)
                connection.set_authorizer(authorize_read_only)
                deadline = time.monotonic() + self.query_timeout
                connection.set_progress_handler(lambda: int(time.monotonic() >= deadline), 1_000)
                return _query(connection, sql, limit, deadline)
            finally:
                connection.close()


def _query(
    connection: sqlite3.Connection,
    sql: str,
    limit: int,
    deadline: float,
) -> dict[str, Any]:
    cursor: sqlite3.Cursor | None = None
    try:
        cursor = connection.execute(sql)
        if cursor.description is None:
            raise Denied(ReasonCode.SYNTHETIC_QUERY_FAILED, "statement returns no result set")

        columns = [description[0] for description in cursor.description]
        rows: list[list[Any]] = []
        serialized_length = 2
        row_limit = min(max(limit, 0), _MAX_QUERY_ROWS)
        truncated = False

        while len(rows) < row_limit:
            row = cursor.fetchone()
            if row is None:
                break
            converted = [_json_value(value) for value in row]
            row_json = json.dumps(converted, ensure_ascii=False, separators=(",", ":"), allow_nan=False)
            additional_length = len(row_json) + (1 if rows else 0)
            if serialized_length + additional_length > _MAX_JSON_ROW_CHARACTERS:
                truncated = True
                break
            rows.append(converted)
            serialized_length += additional_length

        if not truncated:
            extra_row = cursor.fetchone()
            truncated = extra_row is not None
        if time.monotonic() >= deadline:
            raise Denied(ReasonCode.SYNTHETIC_QUERY_FAILED, "query timed out")
        return {"columns": columns, "rows": rows, "truncated": truncated}
    except Denied:
        raise
    except sqlite3.Error as error:
        if time.monotonic() >= deadline:
            raise Denied(ReasonCode.SYNTHETIC_QUERY_FAILED, "query timed out") from None
        raise _query_failure(error) from None
    finally:
        if cursor is not None:
            cursor.close()


def _query_failure(error: sqlite3.Error) -> Denied:
    return Denied(ReasonCode.SYNTHETIC_QUERY_FAILED, str(error)[:300])


def _json_value(value: Any) -> Any:
    if isinstance(value, bytes):
        return f"<blob: {len(value)} bytes>"
    if isinstance(value, float) and not math.isfinite(value):
        return None
    return value


def _quote_identifier(identifier: str) -> str:
    return '"' + identifier.replace('"', '""') + '"'
