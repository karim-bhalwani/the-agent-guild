import json
import logging
from collections.abc import Callable
from typing import Annotated, Any

from mcp.server.mcpserver import MCPServer
from mcp.types import CallToolResult, TextContent, ToolAnnotations
from pydantic import Field

from tag_data_privacy import __version__
from tag_data_privacy.domain.config import ExtractsConfig, SyntheticConfig
from tag_data_privacy.domain.errors import Denied, ReasonCode
from tag_data_privacy.service import Service

_DESCRIPTION_PREFIX = "Metadata only; never returns table rows."
_EXTRACT_DESCRIPTION_PREFIX = (
    "Works only on CSV extracts; rows are returned only if the whole file passes the personal-data check."
)
_SYNTHETIC_DESCRIPTION_PREFIX = (
    "Fake data in SQLite dialect. Use it to test query logic; T-SQL-only syntax may need adjusting."
)
_INSTRUCTIONS = (
    "Database structure without rows. Use list_sources, list_tables, describe_table, and list_relationships to learn "
    "the structure, write the SQL, and run check_query on it. The user runs real queries; never ask for rows or for "
    "another way to read them. To test logic, use create_synthetic and query_synthetic, and say that the data is fake. "
    "Read a user's own CSV file only with read_extract. A result that starts with 'denied:' is final: explain it to "
    "the user instead of trying another tool."
)
_READ_ONLY = ToolAnnotations(read_only_hint=True, idempotent_hint=True, open_world_hint=False)
# It replaces the fake database it made before, and nothing else.
_WRITES_SYNTHETIC = ToolAnnotations(
    read_only_hint=False, destructive_hint=False, idempotent_hint=True, open_world_hint=False
)

_SourceName = Annotated[str, Field(description="A data source name from list_sources.")]
_TableName = Annotated[str, Field(description="A table or view as schema.name, from list_tables.")]


def _bounds(minimum: int, maximum: int) -> dict[str, Any]:
    # For the schema only. The service checks the value itself, so that a refusal is audited.
    return {"minimum": minimum, "maximum": maximum}


def build_server(service: Service) -> MCPServer:
    server = MCPServer("tag-data-privacy", version=__version__, instructions=_INSTRUCTIONS)
    extracts = service.config.extracts if service.config is not None else ExtractsConfig()
    synthetic = service.config.synthetic if service.config is not None else SyntheticConfig()

    @server.tool(
        name="list_sources",
        description=f"{_DESCRIPTION_PREFIX} List configured data sources and their engines.",
        annotations=_READ_ONLY,
    )
    def list_sources() -> CallToolResult:
        return _invoke(service.list_sources)

    @server.tool(
        name="list_tables",
        description=f"{_DESCRIPTION_PREFIX} List tables and views, optionally filtered by schema.",
        annotations=_READ_ONLY,
    )
    def list_tables(
        source: _SourceName,
        schema: Annotated[str | None, Field(description="Only this schema. Leave out for all.")] = None,
    ) -> CallToolResult:
        return _invoke(lambda: service.list_tables(source, schema))

    @server.tool(
        name="describe_table",
        description=f"{_DESCRIPTION_PREFIX} Describe columns, primary keys, and indexes for a table.",
        annotations=_READ_ONLY,
    )
    def describe_table(source: _SourceName, table: _TableName) -> CallToolResult:
        return _invoke(lambda: service.describe_table(source, table))

    @server.tool(
        name="list_relationships",
        description=f"{_DESCRIPTION_PREFIX} List foreign-key relationships for a table.",
        annotations=_READ_ONLY,
    )
    def list_relationships(source: _SourceName, table: _TableName) -> CallToolResult:
        return _invoke(lambda: service.list_relationships(source, table))

    @server.tool(
        name="check_query",
        description=f"{_DESCRIPTION_PREFIX} Check SQL validity and return result-column metadata only.",
        annotations=_READ_ONLY,
    )
    def check_query(
        source: _SourceName,
        sql: Annotated[
            str, Field(description="One SELECT statement in the source's dialect.", json_schema_extra={"maxLength": 20_000})
        ],
    ) -> CallToolResult:
        return _invoke(lambda: service.check_query(source, sql))

    @server.tool(
        name="list_extracts",
        description=f"{_EXTRACT_DESCRIPTION_PREFIX} List available extracts.",
        annotations=_READ_ONLY,
    )
    def list_extracts() -> CallToolResult:
        return _invoke(service.list_extracts)

    @server.tool(
        name="read_extract",
        description=f"{_EXTRACT_DESCRIPTION_PREFIX} Read a checked extract.",
        annotations=_READ_ONLY,
    )
    def read_extract(
        name: Annotated[str, Field(description="An extract name from list_extracts.")],
        limit: Annotated[
            int, Field(description="Rows to return.", json_schema_extra=_bounds(1, extracts.max_rows_returned))
        ] = 50,
        columns: Annotated[
            list[str] | None, Field(description="Only these columns. Leave out for all; name them to return less.")
        ] = None,
    ) -> CallToolResult:
        return _invoke(lambda: service.read_extract(name, limit, columns))

    @server.tool(
        name="create_synthetic",
        description=f"{_SYNTHETIC_DESCRIPTION_PREFIX} Generate bounded fake tables from metadata.",
        annotations=_WRITES_SYNTHETIC,
    )
    def create_synthetic(
        source: _SourceName,
        tables: Annotated[
            list[str],
            Field(
                description="Tables to imitate, as schema.name. Include the tables that foreign keys point to.",
                json_schema_extra={"minItems": 1, "maxItems": synthetic.max_tables},
            ),
        ],
        rows_per_table: Annotated[
            int, Field(description="Rows per table.", json_schema_extra=_bounds(1, synthetic.max_rows_per_table))
        ] = 200,
        seed: Annotated[int, Field(description="The same seed gives the same data.")] = 17,
    ) -> CallToolResult:
        return _invoke(lambda: service.create_synthetic(source, tables, rows_per_table, seed))

    @server.tool(
        name="query_synthetic",
        description=f"{_SYNTHETIC_DESCRIPTION_PREFIX} Run a bounded read-only query on generated fake tables.",
        annotations=_READ_ONLY,
    )
    def query_synthetic(
        source: _SourceName,
        sql: Annotated[
            str, Field(description="One SELECT statement in SQLite dialect.", json_schema_extra={"maxLength": 20_000})
        ],
        limit: Annotated[int, Field(description="Rows to return.", json_schema_extra=_bounds(1, 1_000))] = 100,
    ) -> CallToolResult:
        return _invoke(lambda: service.query_synthetic(source, sql, limit))

    logging.getLogger("mcp").setLevel(logging.CRITICAL + 1)
    return server


def _invoke(operation: Callable[[], dict[str, Any]]) -> CallToolResult:
    try:
        response = operation()
        text = json.dumps(response, ensure_ascii=False, separators=(",", ":"))
        return CallToolResult(content=[TextContent(type="text", text=text)], structured_content=response)
    except Denied as error:
        return _error_result(str(error))
    except Exception:
        return _error_result(f"denied: {ReasonCode.INTERNAL_ERROR.value}")


def _error_result(message: str) -> CallToolResult:
    return CallToolResult(
        content=[TextContent(type="text", text=message)],
        is_error=True,
    )
