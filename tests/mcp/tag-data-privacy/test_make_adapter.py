import pytest

from tag_data_privacy.adapters import make_adapter
from tag_data_privacy.adapters.sqlite import SqliteAdapter
from tag_data_privacy.adapters.sqlserver import SqlServerAdapter
from tag_data_privacy.domain.config import DataSourceConfig
from tag_data_privacy.domain.errors import Denied, ReasonCode


@pytest.mark.parametrize(
    ("source", "expected_type", "environment_name", "environment_value"),
    [
        (DataSourceConfig("sqlite", path_env="DB_PATH"), SqliteAdapter, "DB_PATH", "database.sqlite"),
        (
            DataSourceConfig("sqlserver", connection_string_env="DB_CONNECTION"),
            SqlServerAdapter,
            "DB_CONNECTION",
            "Server=local",
        ),
    ],
)
def test_make_adapter_resolves_environment_values_at_call_time(
    source,
    expected_type,
    environment_name,
    environment_value,
):
    adapter = make_adapter(source, environ={environment_name: environment_value})

    assert isinstance(adapter, expected_type)


@pytest.mark.parametrize(
    ("source", "environment_name"),
    [
        (DataSourceConfig("sqlite", path_env="DB_PATH"), "DB_PATH"),
        (DataSourceConfig("sqlserver", connection_string_env="DB_CONNECTION"), "DB_CONNECTION"),
    ],
)
@pytest.mark.parametrize("value", [None, "", "   ", "placeholder"])
def test_make_adapter_denies_missing_blank_and_unresolved_environment_values(
    source,
    environment_name,
    value,
):
    environment = {} if value is None else {environment_name: value}
    if value == "placeholder":
        environment[environment_name] = f"${{{environment_name}}}"

    with pytest.raises(Denied) as error:
        make_adapter(source, environ=environment)

    assert error.value.code is ReasonCode.CONFIG_ENV_MISSING
    assert error.value.detail == f"name={environment_name}"
