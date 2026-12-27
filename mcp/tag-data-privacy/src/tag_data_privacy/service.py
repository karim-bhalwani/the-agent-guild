import json
import threading
from collections.abc import Callable, Mapping
from pathlib import Path
from typing import Any, Literal

from tag_data_privacy import __version__
from tag_data_privacy.adapters import make_adapter
from tag_data_privacy.adapters import csv_files
from tag_data_privacy.adapters.synthetic_store import SyntheticStore
from tag_data_privacy.domain.config import Config, DataSourceConfig
from tag_data_privacy.domain.errors import Denied, ReasonCode
from tag_data_privacy.domain.models import Column, Table
from tag_data_privacy.domain.ports import AuditSink, MetadataAdapter
from tag_data_privacy.domain.rowcount import round_rowcount
from tag_data_privacy.domain.synthetic import generate_synthetic

_MAX_ARGUMENT_BYTES = 25_000
_MAX_STRING_LENGTH = 200
_MAX_SQL_LENGTH = 20_000
_MAX_LIST_ITEMS = 50
_MAX_TABLES = 2_000
_WRITABLE_WARNING = (
    "This login can change data. The server only reads metadata, but tell the user that a read-only login is safer."
)


class Service:
    def __init__(
        self,
        config: Config | None,
        audit: AuditSink,
        adapter_factory: Callable[[DataSourceConfig], MetadataAdapter] = make_adapter,
        config_dir: Path | None = None,
    ) -> None:
        self.config = config
        self.audit = audit
        self.adapter_factory = adapter_factory
        self.config_dir = config_dir
        self._call_count = 0
        self._budget_lock = threading.Lock()
        self._login_can_write: dict[str, bool | None] = {}

    def list_extracts(self) -> dict[str, Any]:
        return self._execute("list_extracts", {}, None, lambda config: csv_files.list_extracts(self._extract_dir()))

    def read_extract(self, name: str, limit: int = 50, columns: list[str] | None = None) -> dict[str, Any]:
        return self._execute(
            "read_extract",
            {"name": name, "limit": limit, "columns": columns},
            None,
            lambda config: csv_files.read_extract(
                self._extract_dir(),
                name,
                limit,
                columns,
                config.extracts,
                config.blocked_column_names,
                config.blocked_column_words,
            ),
        )

    def _extract_dir(self) -> Path:
        if self.config_dir is None:
            raise Denied(ReasonCode.CONFIG_UNAVAILABLE)
        return self.config_dir

    def list_sources(self) -> dict[str, Any]:
        return self._execute("list_sources", {}, None, self._list_sources)

    def list_tables(self, source: str, schema: str | None = None) -> dict[str, Any]:
        return self._execute(
            "list_tables",
            {"source": source, "schema": schema},
            source,
            lambda config: self._list_tables(config, source, schema),
        )

    def describe_table(self, source: str, table: str) -> dict[str, Any]:
        return self._execute(
            "describe_table",
            {"source": source, "table": table},
            source,
            lambda config: self._describe_table(config, source, table),
        )

    def list_relationships(self, source: str, table: str) -> dict[str, Any]:
        return self._execute(
            "list_relationships",
            {"source": source, "table": table},
            source,
            lambda config: self._list_relationships(config, source, table),
        )

    def check_query(self, source: str, sql: str) -> dict[str, Any]:
        return self._execute(
            "check_query",
            {"source": source, "sql": sql},
            source,
            lambda config: self._check_query(config, source, sql),
        )

    def create_synthetic(
        self,
        source: str,
        tables: list[str],
        rows_per_table: int = 200,
        seed: int = 17,
    ) -> dict[str, Any]:
        """Create a synthetic SQLite database from source metadata."""
        return self._execute(
            "create_synthetic",
            {"source": source, "tables": tables, "rows_per_table": rows_per_table, "seed": seed},
            source,
            lambda config: self._create_synthetic(config, source, tables, rows_per_table, seed),
        )

    def query_synthetic(self, source: str, sql: str, limit: int = 100) -> dict[str, Any]:
        """Query a source's synthetic SQLite database."""
        return self._execute(
            "query_synthetic",
            {"source": source, "sql": sql, "limit": limit},
            source,
            lambda _config: self._synthetic_store().query(source, sql, limit),
        )

    def _execute(
        self,
        tool: str,
        arguments: dict[str, Any],
        source: str | None,
        operation: Callable[[Config], dict[str, Any]],
    ) -> dict[str, Any]:
        decision: Literal["allow", "deny"] = "deny"
        reason = ReasonCode.INTERNAL_ERROR.value
        try:
            config = self.config
            with self._budget_lock:
                self._call_count += 1
                call_number = self._call_count
            if config is not None and call_number > config.max_calls_per_process:
                raise Denied(
                    ReasonCode.BUDGET_EXCEEDED,
                    f"{config.max_calls_per_process} calls used since the server started; the user can restart it",
                )
            if config is None:
                raise Denied(ReasonCode.CONFIG_UNAVAILABLE)
            if _input_exceeds_limits(arguments):
                raise Denied(ReasonCode.INPUT_TOO_LARGE)
            if source is not None and (not isinstance(source, str) or source not in config.data_sources):
                raise Denied(ReasonCode.UNKNOWN_SOURCE)

            result = operation(config)
            decision = "allow"
            reason = "ok"
            return result
        except Denied as error:
            reason = error.code.value
            raise
        except Exception:
            reason = ReasonCode.INTERNAL_ERROR.value
            raise Denied(ReasonCode.INTERNAL_ERROR) from None
        finally:
            configured_source = (
                source
                if self.config is not None and isinstance(source, str) and source in self.config.data_sources
                else None
            )
            self.audit.write(
                tool=tool,
                decision=decision,
                reason=reason,
                source=configured_source,
            )

    def _list_sources(self, config: Config) -> dict[str, Any]:
        return {
            "server": "tag-data-privacy",
            "version": __version__,
            "sources": [
                {"name": name, "engine": source.engine} for name, source in sorted(config.data_sources.items())
            ],
            "calls_left": max(0, config.max_calls_per_process - self._call_count),
        }

    def _adapter(self, config: Config, source: str) -> MetadataAdapter:
        return self.adapter_factory(config.data_sources[source])

    def _list_tables(self, config: Config, source: str, schema: str | None) -> dict[str, Any]:
        tables = self._adapter(config, source).list_tables(schema)
        output = [self._table(table, config) for table in tables[:_MAX_TABLES]]
        result: dict[str, Any] = {"tables": output}
        if len(tables) > _MAX_TABLES:
            result["truncated"] = True
        if self._can_write(config, source):
            result["warning"] = _WRITABLE_WARNING
        return result

    def _can_write(self, config: Config, source: str) -> bool:
        """Ask once per source. A failed check stays silent, because the listing itself worked."""
        if source not in self._login_can_write:
            try:
                self._login_can_write[source] = self._adapter(config, source).login_can_write()
            except Exception:
                self._login_can_write[source] = None
        return self._login_can_write[source] is True

    @staticmethod
    def _table(table: Table, config: Config) -> dict[str, Any]:
        row_count = table.row_count
        if config.metadata.row_counts == "none" or row_count is None:
            row_count = None
        else:
            row_count = round_rowcount(row_count)
        return {
            "schema": table.schema,
            "name": table.name,
            "kind": table.kind,
            "row_count": row_count,
        }

    def _describe_table(self, config: Config, source: str, table: str) -> dict[str, Any]:
        detail = self._adapter(config, source).describe_table(table)
        return {
            "schema": detail.schema,
            "name": detail.name,
            "kind": detail.kind,
            "columns": [self._column(column) | self._column_details(column) for column in detail.columns],
            "primary_key": list(detail.primary_key),
            "indexes": [
                {"name": index.name, "columns": list(index.columns), "unique": index.unique} for index in detail.indexes
            ],
        }

    @staticmethod
    def _column(column: Column) -> dict[str, Any]:
        return {"name": column.name, "type": column.type, "nullable": column.nullable}

    @staticmethod
    def _column_details(column: Column) -> dict[str, Any]:
        return {"is_identity": column.is_identity, "is_computed": column.is_computed}

    def _list_relationships(self, config: Config, source: str, table: str) -> dict[str, Any]:
        relationships = self._adapter(config, source).list_relationships(table)
        return {
            "foreign_keys": [
                {
                    "name": foreign_key.name,
                    "table": foreign_key.table,
                    "columns": list(foreign_key.columns),
                    "references_table": foreign_key.references_table,
                    "references_columns": list(foreign_key.references_columns),
                    "direction": foreign_key.direction,
                }
                for foreign_key in relationships
            ]
        }

    def _check_query(self, config: Config, source: str, sql: str) -> dict[str, Any]:
        query = self._adapter(config, source).check_query(sql)
        if query.valid:
            return {"valid": True, "columns": [self._column(column) for column in query.columns]}
        return {
            "valid": False,
            "error_number": query.error_number,
            "sqlstate": query.sqlstate,
            "message": query.message,
        }

    def _create_synthetic(
        self,
        config: Config,
        source: str,
        tables: list[str],
        rows_per_table: int,
        seed: int,
    ) -> dict[str, Any]:
        limits = config.synthetic
        if not isinstance(tables, list) or not 1 <= len(tables) <= limits.max_tables:
            raise Denied(
                ReasonCode.INPUT_INVALID,
                f"tables must have 1 to {limits.max_tables} items",
            )
        if not all(isinstance(table, str) for table in tables):
            raise Denied(
                ReasonCode.INPUT_INVALID,
                f"tables must have 1 to {limits.max_tables} items",
            )
        if (
            isinstance(rows_per_table, bool)
            or not isinstance(rows_per_table, int)
            or not 1 <= rows_per_table <= limits.max_rows_per_table
        ):
            raise Denied(
                ReasonCode.INPUT_INVALID,
                f"rows_per_table must be 1 to {limits.max_rows_per_table}",
            )

        adapter = self._adapter(config, source)
        resolved_tables = []
        seen_tables: set[str] = set()
        for requested_table in tables:
            detail = adapter.describe_table(requested_table)
            table_key = f"{detail.schema}.{detail.name}"
            if table_key not in seen_tables:
                seen_tables.add(table_key)
                resolved_tables.append(detail)

        relationships = []
        for detail in resolved_tables:
            relationships.extend(
                foreign_key
                for foreign_key in adapter.list_relationships(f"{detail.schema}.{detail.name}")
                if foreign_key.direction == "outgoing"
            )
        generated = generate_synthetic(resolved_tables, relationships, rows_per_table, seed)
        self._synthetic_store().create(source, generated)
        return {
            "database": source,
            "tables": [
                {"name": table.name, "source_table": table.source_table, "rows": len(table.rows)} for table in generated
            ],
            "dialect": "sqlite",
        }

    def _synthetic_store(self) -> SyntheticStore:
        if self.config_dir is None:
            raise Denied(ReasonCode.CONFIG_UNAVAILABLE)
        return SyntheticStore(self.config_dir)


def _input_exceeds_limits(arguments: Mapping[str, Any]) -> bool:
    try:
        argument_bytes = json.dumps(arguments, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    except (TypeError, ValueError):
        return True
    if len(argument_bytes) > _MAX_ARGUMENT_BYTES:
        return True
    return _value_exceeds_limits(arguments)


def _value_exceeds_limits(value: Any, key: str | None = None) -> bool:
    if isinstance(value, str):
        maximum = _MAX_SQL_LENGTH if key == "sql" else _MAX_STRING_LENGTH
        return len(value) > maximum
    if isinstance(value, list):
        return len(value) > _MAX_LIST_ITEMS or any(_value_exceeds_limits(item) for item in value)
    if isinstance(value, dict):
        return any(_value_exceeds_limits(item, item_key) for item_key, item in value.items())
    return False
