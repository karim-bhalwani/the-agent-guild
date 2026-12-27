from dataclasses import dataclass
from typing import Any


@dataclass
class ScriptedResult:
    rows: list[tuple[Any, ...]]
    description: tuple[tuple[Any, ...], ...] | None
    fetch_error: Exception | None = None


class FakeCursor:
    def __init__(self, connection: "FakeConnection") -> None:
        self.connection = connection
        self.description: tuple[tuple[Any, ...], ...] | None = None
        self.rows: list[tuple[Any, ...]] = []
        self.fetch_error: Exception | None = None

    def execute(self, sql: str, *params: Any) -> "FakeCursor":
        parameters = params[0] if len(params) == 1 and isinstance(params[0], tuple) else params
        self.connection.executed.append((sql, parameters))
        script = self.connection.responses[sql]
        if isinstance(script, Exception):
            raise script
        self.description = script.description
        self.rows = script.rows
        self.fetch_error = script.fetch_error
        return self

    def fetchall(self) -> list[tuple[Any, ...]]:
        if self.fetch_error is not None:
            raise self.fetch_error
        return self.rows

    def close(self) -> None:
        return None


class FakeConnection:
    def __init__(self, responses: dict[str, ScriptedResult | Exception]) -> None:
        self.responses = responses
        self.executed: list[tuple[str, tuple[Any, ...]]] = []
        self.timeout: int | None = None
        self.closed = False

    def cursor(self) -> FakeCursor:
        return FakeCursor(self)

    def close(self) -> None:
        self.closed = True


class FakeConnect:
    def __init__(
        self,
        connection: FakeConnection | None = None,
        error: Exception | None = None,
    ) -> None:
        self.connection = connection
        self.error = error
        self.calls: list[tuple[tuple[Any, ...], dict[str, Any]]] = []

    def __call__(self, *args: Any, **kwargs: Any) -> FakeConnection:
        self.calls.append((args, kwargs))
        if self.error is not None:
            raise self.error
        if self.connection is None:
            raise AssertionError("FakeConnect needs a connection or error")
        return self.connection


def odbc_error(sqlstate: str | None, message: str) -> Exception:
    error = Exception(sqlstate, message)
    return error
