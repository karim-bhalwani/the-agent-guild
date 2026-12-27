from dataclasses import dataclass
from typing import Literal


@dataclass(frozen=True)
class Table:
    schema: str
    name: str
    kind: Literal["table", "view"]
    row_count: int | None


@dataclass(frozen=True)
class Column:
    name: str
    type: str | None
    nullable: bool | None
    is_identity: bool = False
    is_computed: bool = False
    max_length: int | None = None


@dataclass(frozen=True)
class ForeignKey:
    name: str
    table: str
    columns: tuple[str, ...]
    references_table: str
    references_columns: tuple[str, ...]
    direction: Literal["outgoing", "incoming"]


@dataclass(frozen=True)
class Index:
    name: str
    columns: tuple[str, ...]
    unique: bool


@dataclass(frozen=True)
class TableDetail:
    schema: str
    name: str
    kind: Literal["table", "view"]
    columns: tuple[Column, ...]
    primary_key: tuple[str, ...]
    indexes: tuple[Index, ...]


@dataclass(frozen=True)
class QueryCheck:
    valid: bool
    columns: tuple[Column, ...] = ()
    error_number: int | None = None
    sqlstate: str | None = None
    message: str | None = None
