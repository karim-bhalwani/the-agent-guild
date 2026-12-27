import json
import re
from dataclasses import dataclass
from pathlib import Path
from types import MappingProxyType
from typing import Literal, Mapping

from tag_data_privacy.domain.errors import Denied, ReasonCode

_TOP_LEVEL_KEYS = {
    "version",
    "data_sources",
    "metadata",
    "extracts",
    "synthetic",
    "blocked_column_names",
    "blocked_column_words",
    "max_calls_per_process",
}
_SOURCE_NAME = re.compile(r"^[a-z][a-z0-9_]{0,62}$")
_ENVIRONMENT_NAME = re.compile(r"^[A-Z][A-Z0-9_]{0,63}$")
_DEFAULT_BLOCKED_COLUMN_NAMES = (
    "name",
    "email",
    "phone",
    "address",
    "birth",
    "dob",
    "ssn",
    "national id",
    "postal",
    "zip",
    "member id",
    "claim id",
)
_DEFAULT_BLOCKED_COLUMN_WORDS = ("sin",)


@dataclass(frozen=True)
class DataSourceConfig:
    engine: Literal["sqlserver", "sqlite"]
    connection_string_env: str | None = None
    path_env: str | None = None


@dataclass(frozen=True)
class MetadataConfig:
    row_counts: Literal["rounded", "none"] = "rounded"


@dataclass(frozen=True)
class ExtractsConfig:
    max_file_bytes: int = 52_428_800
    max_scan_rows: int = 200_000
    max_rows_returned: int = 200


@dataclass(frozen=True)
class SyntheticConfig:
    max_tables: int = 10
    max_rows_per_table: int = 1_000


@dataclass(frozen=True)
class Config:
    version: int
    data_sources: Mapping[str, DataSourceConfig]
    metadata: MetadataConfig
    extracts: ExtractsConfig
    synthetic: SyntheticConfig
    blocked_column_names: tuple[str, ...]
    blocked_column_words: tuple[str, ...]
    max_calls_per_process: int


def load_config(path: str | Path) -> Config:
    """Load and validate a user-owned server configuration file."""
    try:
        raw = json.loads(Path(path).read_text(encoding="utf-8-sig"))
    except (OSError, UnicodeError, json.JSONDecodeError) as error:
        raise Denied(ReasonCode.CONFIG_UNAVAILABLE) from error

    try:
        return _parse_config(raw)
    except (TypeError, ValueError) as error:
        raise Denied(ReasonCode.CONFIG_UNAVAILABLE) from error


def _parse_config(raw: object) -> Config:
    data = _object(raw)
    _only_keys(data, _TOP_LEVEL_KEYS)
    if "version" not in data or "data_sources" not in data:
        raise ValueError("required configuration keys are missing")

    version = data["version"]
    if isinstance(version, bool) or not isinstance(version, int) or version != 1:
        raise ValueError("unsupported configuration version")

    sources = _parse_sources(data["data_sources"])
    metadata = _parse_metadata(data.get("metadata", {}))
    extracts = _parse_extracts(data.get("extracts", {}))
    synthetic = _parse_synthetic(data.get("synthetic", {}))
    blocked_names = _parse_blocked_entries(data.get("blocked_column_names", list(_DEFAULT_BLOCKED_COLUMN_NAMES)))
    blocked_words = _parse_blocked_entries(data.get("blocked_column_words", list(_DEFAULT_BLOCKED_COLUMN_WORDS)))
    max_calls = _integer(data.get("max_calls_per_process", 500), minimum=0)

    return Config(
        version=version,
        data_sources=MappingProxyType(sources),
        metadata=metadata,
        extracts=extracts,
        synthetic=synthetic,
        blocked_column_names=blocked_names,
        blocked_column_words=blocked_words,
        max_calls_per_process=max_calls,
    )


def _parse_sources(raw: object) -> dict[str, DataSourceConfig]:
    sources = _object(raw)
    parsed: dict[str, DataSourceConfig] = {}
    for name, value in sources.items():
        if not isinstance(name, str) or _SOURCE_NAME.fullmatch(name) is None:
            raise ValueError("invalid source name")
        source = _object(value)
        engine = source.get("engine")
        if engine == "sqlserver":
            _only_keys(source, {"engine", "connection_string_env"})
            environment_name = _environment_name(source.get("connection_string_env"))
            parsed[name] = DataSourceConfig(engine="sqlserver", connection_string_env=environment_name)
        elif engine == "sqlite":
            _only_keys(source, {"engine", "path_env"})
            environment_name = _environment_name(source.get("path_env"))
            parsed[name] = DataSourceConfig(engine="sqlite", path_env=environment_name)
        else:
            raise ValueError("unsupported source engine")
    return parsed


def _parse_metadata(raw: object) -> MetadataConfig:
    metadata = _object(raw)
    _only_keys(metadata, {"row_counts"})
    row_counts = metadata.get("row_counts", "rounded")
    if row_counts == "rounded":
        return MetadataConfig(row_counts="rounded")
    if row_counts == "none":
        return MetadataConfig(row_counts="none")
    raise ValueError("invalid row-count mode")


def _parse_extracts(raw: object) -> ExtractsConfig:
    extracts = _object(raw)
    _only_keys(extracts, {"max_file_bytes", "max_scan_rows", "max_rows_returned"})
    max_file_bytes = _integer(extracts.get("max_file_bytes", 52_428_800), minimum=1)
    max_scan_rows = _integer(extracts.get("max_scan_rows", 200_000), minimum=1)
    max_rows_returned = _integer(extracts.get("max_rows_returned", 200), minimum=1, maximum=1_000)
    return ExtractsConfig(
        max_file_bytes=max_file_bytes,
        max_scan_rows=max_scan_rows,
        max_rows_returned=max_rows_returned,
    )


def _parse_synthetic(raw: object) -> SyntheticConfig:
    synthetic = _object(raw)
    _only_keys(synthetic, {"max_tables", "max_rows_per_table"})
    max_tables = _integer(synthetic.get("max_tables", 10), minimum=1)
    max_rows_per_table = _integer(synthetic.get("max_rows_per_table", 1_000), minimum=1, maximum=10_000)
    return SyntheticConfig(max_tables=max_tables, max_rows_per_table=max_rows_per_table)


def _parse_blocked_entries(raw: object) -> tuple[str, ...]:
    if not isinstance(raw, list) or not all(isinstance(entry, str) for entry in raw):
        raise ValueError("blocked column entries must be strings")
    for entry in raw:
        if not any(character.isalnum() for character in entry) or any(
            not character.isalnum() and character not in " _-" for character in entry
        ):
            raise ValueError("invalid blocked column entry")
    return tuple(raw)


def _environment_name(raw: object) -> str:
    if not isinstance(raw, str) or _ENVIRONMENT_NAME.fullmatch(raw) is None:
        raise ValueError("invalid environment variable name")
    return raw


def _integer(raw: object, *, minimum: int, maximum: int | None = None) -> int:
    if isinstance(raw, bool) or not isinstance(raw, int) or raw < minimum:
        raise ValueError("invalid integer limit")
    if maximum is not None and raw > maximum:
        raise ValueError("integer limit exceeds maximum")
    return raw


def _object(raw: object) -> dict[str, object]:
    if not isinstance(raw, dict):
        raise ValueError("expected an object")
    return raw


def _only_keys(value: dict[str, object], allowed: set[str]) -> None:
    if value.keys() - allowed:
        raise ValueError("unknown configuration key")
