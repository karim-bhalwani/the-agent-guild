from typing import Literal, Protocol

from tag_data_privacy.domain.models import ForeignKey, QueryCheck, Table, TableDetail


class MetadataAdapter(Protocol):
    def list_tables(self, schema: str | None = None) -> list[Table]: ...

    def login_can_write(self) -> bool | None: ...

    def describe_table(self, table: str) -> TableDetail: ...

    def list_relationships(self, table: str) -> list[ForeignKey]: ...

    def check_query(self, sql: str) -> QueryCheck: ...


class AuditSink(Protocol):
    def write(
        self,
        *,
        tool: str,
        decision: Literal["allow", "deny"],
        reason: str,
        source: str | None,
    ) -> None: ...
