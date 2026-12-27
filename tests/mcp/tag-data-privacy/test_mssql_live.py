import os

import pytest

from tag_data_privacy.adapters.sqlserver import SqlServerAdapter


@pytest.mark.mssql
def test_mssql_read_only_metadata_and_query_check():
    connection_string = os.environ.get("TAG_DP_TEST_MSSQL_CONNECTION")
    if not connection_string:
        pytest.skip("TAG_DP_TEST_MSSQL_CONNECTION is not configured")

    adapter = SqlServerAdapter(connection_string)
    tables = adapter.list_tables()
    if not isinstance(tables, list):
        pytest.fail("list_tables did not return a list")
    if tables:
        schema = tables[0].schema
        scoped_tables = adapter.list_tables(schema=schema)
        if not isinstance(scoped_tables, list):
            pytest.fail("schema-filtered list_tables did not return a list")
        if not all(table.schema == schema for table in scoped_tables):
            pytest.fail("schema-filtered list_tables returned unexpected metadata")
        for table in tables[:10]:
            table_name = f"{table.schema}.{table.name}"
            detail = adapter.describe_table(table_name)
            if not isinstance(detail.columns, tuple):
                pytest.fail("describe_table did not return column metadata")
            if not isinstance(adapter.list_relationships(table_name), list):
                pytest.fail("list_relationships did not return a list")

    if adapter.login_can_write() not in (True, False):
        pytest.fail("login_can_write could not read the login's permissions")

    valid_query = adapter.check_query("SELECT 1 AS value")
    assert valid_query.valid is True
    assert len(valid_query.columns) == 1
    if not any(column.name == "value" for column in valid_query.columns):
        pytest.fail("query metadata did not include its selected column")

    missing_query = adapter.check_query("SELECT * FROM dbo.__tag_dp_missing__")
    assert missing_query.valid is False
    assert missing_query.error_number == 208
    if not all(
        provider_name not in (missing_query.message or "")
        for provider_name in ("Microsoft", "ODBC")
    ):
        pytest.fail("query error exposed driver details")

    no_result = adapter.check_query("DECLARE @x int = 1")
    assert no_result.valid is False
    assert no_result.message == "statement returns no result set"
