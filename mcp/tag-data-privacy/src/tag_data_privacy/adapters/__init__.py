import os
from collections.abc import Mapping

from tag_data_privacy.adapters.sqlite import SqliteAdapter
from tag_data_privacy.adapters.sqlserver import SqlServerAdapter
from tag_data_privacy.domain.config import DataSourceConfig
from tag_data_privacy.domain.errors import Denied, ReasonCode


def make_adapter(
    source: DataSourceConfig,
    environ: Mapping[str, str] = os.environ,
) -> SqliteAdapter | SqlServerAdapter:
    if source.engine == "sqlite":
        name = source.path_env
        if name is None:
            raise Denied(ReasonCode.CONFIG_ENV_MISSING, "name=unknown")
        value = _environment_value(name, environ)
        return SqliteAdapter(value)

    name = source.connection_string_env
    if name is None:
        raise Denied(ReasonCode.CONFIG_ENV_MISSING, "name=unknown")
    value = _environment_value(name, environ)
    return SqlServerAdapter(value)


def _environment_value(name: str, environ: Mapping[str, str]) -> str:
    value = environ.get(name)
    if value is None or not value.strip() or value == f"${{{name}}}":
        raise Denied(ReasonCode.CONFIG_ENV_MISSING, f"name={name}")
    return value
