import json
from pathlib import Path

import pytest

from tag_data_privacy.domain.config import Config, load_config
from tag_data_privacy.domain.errors import Denied, ReasonCode


def write_config(tmp_path, value):
    path = tmp_path / "config.json"
    path.write_text(json.dumps(value), encoding="utf-8")
    return path


def config_with(**changes):
    config = {
        "version": 1,
        "data_sources": {
            "sales": {
                "engine": "sqlserver",
                "connection_string_env": "TAG_DP_SALES_CONNECTION",
            },
            "local": {"engine": "sqlite", "path_env": "TAG_DP_LOCAL_SQLITE"},
        },
    }
    config.update(changes)
    return config


def assert_config_unavailable(path):
    with pytest.raises(Denied) as error:
        load_config(path)
    assert error.value.code is ReasonCode.CONFIG_UNAVAILABLE
    assert error.value.detail is None


def test_ac_mcp_1_accepts_required_keys_and_all_defaults(tmp_path):
    config = load_config(write_config(tmp_path, config_with()))

    assert isinstance(config, Config)
    assert config.version == 1
    assert config.metadata.row_counts == "rounded"
    assert config.extracts.max_file_bytes == 52_428_800
    assert config.extracts.max_scan_rows == 200_000
    assert config.extracts.max_rows_returned == 200
    assert config.synthetic.max_tables == 10
    assert config.synthetic.max_rows_per_table == 1_000
    assert config.blocked_column_names == (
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
    assert config.blocked_column_words == ("sin",)
    assert config.max_calls_per_process == 500


@pytest.mark.parametrize(
    "config",
    [
        {"version": 1, "data_sources": {}, "unexpected": True},
        config_with(metadata={"row_counts": "rounded", "unexpected": True}),
        config_with(extracts={"max_file_bytes": 1, "unexpected": True}),
        config_with(synthetic={"max_tables": 1, "unexpected": True}),
        {"version": 1, "data_sources": {"db": {"engine": "sqlite", "path_env": "DB_PATH", "extra": 1}}},
    ],
)
def test_ac_mcp_1_rejects_unknown_keys_at_every_level(tmp_path, config):
    assert_config_unavailable(write_config(tmp_path, config))


@pytest.mark.parametrize("config", [{"data_sources": {}}, {"version": 1}])
def test_ac_mcp_1_requires_version_and_data_sources(tmp_path, config):
    assert_config_unavailable(write_config(tmp_path, config))


@pytest.mark.parametrize("version", [0, 2, True, "1"])
def test_ac_mcp_1_rejects_invalid_versions(tmp_path, version):
    assert_config_unavailable(write_config(tmp_path, config_with(version=version)))


@pytest.mark.parametrize("name", ["Sales", "_sales", "1sales", "a" * 64])
def test_ac_mcp_1_rejects_invalid_source_names(tmp_path, name):
    assert_config_unavailable(
        write_config(tmp_path, {"version": 1, "data_sources": {name: {"engine": "sqlite", "path_env": "DB_PATH"}}})
    )


@pytest.mark.parametrize(
    "source",
    [
        {"engine": "sqlserver"},
        {"engine": "sqlite"},
        {"engine": "other", "path_env": "DB_PATH"},
        {"engine": "sqlserver", "connection_string_env": "DB_PATH", "path_env": "DB_PATH"},
    ],
)
def test_ac_mcp_1_rejects_invalid_source_definitions(tmp_path, source):
    assert_config_unavailable(write_config(tmp_path, {"version": 1, "data_sources": {"db": source}}))


@pytest.mark.parametrize("environment_name", ["lowercase", "1DB", "DB-NAME", "A" * 65])
def test_ac_mcp_1_rejects_invalid_environment_variable_names(tmp_path, environment_name):
    source = {"engine": "sqlite", "path_env": environment_name}
    assert_config_unavailable(write_config(tmp_path, {"version": 1, "data_sources": {"db": source}}))


@pytest.mark.parametrize("row_counts", ["rounded", "none"])
def test_ac_mcp_1_accepts_supported_row_count_modes(tmp_path, row_counts):
    config = load_config(write_config(tmp_path, config_with(metadata={"row_counts": row_counts})))

    assert config.metadata.row_counts == row_counts


@pytest.mark.parametrize("row_counts", ["exact", None, True])
def test_ac_mcp_1_rejects_unsupported_row_count_modes(tmp_path, row_counts):
    assert_config_unavailable(write_config(tmp_path, config_with(metadata={"row_counts": row_counts})))


@pytest.mark.parametrize(
    ("section", "key", "value"),
    [
        ("extracts", "max_file_bytes", 1),
        ("extracts", "max_scan_rows", 1),
        ("extracts", "max_rows_returned", 1),
        ("synthetic", "max_tables", 1),
        ("synthetic", "max_rows_per_table", 1),
    ],
)
def test_ac_mcp_1_accepts_positive_limits(tmp_path, section, key, value):
    config = load_config(write_config(tmp_path, config_with(**{section: {key: value}})))

    assert getattr(getattr(config, section), key) == value


@pytest.mark.parametrize(
    ("section", "key", "value"),
    [("extracts", "max_rows_returned", 1_000), ("synthetic", "max_rows_per_table", 10_000)],
)
def test_ac_mcp_1_accepts_documented_limit_upper_bounds(tmp_path, section, key, value):
    config = load_config(write_config(tmp_path, config_with(**{section: {key: value}})))

    assert getattr(getattr(config, section), key) == value


@pytest.mark.parametrize(
    ("section", "key", "value"),
    [
        ("extracts", "max_file_bytes", 0),
        ("extracts", "max_file_bytes", True),
        ("extracts", "max_scan_rows", -1),
        ("extracts", "max_scan_rows", False),
        ("extracts", "max_rows_returned", 1001),
        ("extracts", "max_rows_returned", True),
        ("synthetic", "max_tables", 0),
        ("synthetic", "max_tables", False),
        ("synthetic", "max_rows_per_table", 10001),
        ("synthetic", "max_rows_per_table", True),
    ],
)
def test_ac_mcp_1_rejects_invalid_limits(tmp_path, section, key, value):
    assert_config_unavailable(write_config(tmp_path, config_with(**{section: {key: value}})))


def test_ac_mcp_1_accepts_valid_blocked_column_names(tmp_path):
    config = load_config(write_config(tmp_path, config_with(blocked_column_names=["email", "national_id"])))

    assert config.blocked_column_names == ("email", "national_id")


def test_ac_mcp_1_rejects_regex_in_blocked_column_names(tmp_path):
    assert_config_unavailable(write_config(tmp_path, config_with(blocked_column_names=["["])))


@pytest.mark.parametrize("key", ["blocked_column_names", "blocked_column_words"])
@pytest.mark.parametrize("entries", [[], ["member id", "sin", "value_2", "é-name"]])
def test_ac_mcp_1_accepts_blocked_column_word_lists(tmp_path, key, entries):
    config = load_config(write_config(tmp_path, config_with(**{key: entries})))
    assert getattr(config, key) == tuple(entries)


@pytest.mark.parametrize("key", ["blocked_column_names", "blocked_column_words"])
@pytest.mark.parametrize("entries", [None, "name", [42], [""], ["_ - "], ["name$"], ["[name]"], ["a.b"], ["a\tb"]])
def test_ac_mcp_1_rejects_invalid_blocked_column_word_lists(tmp_path, key, entries):
    assert_config_unavailable(write_config(tmp_path, config_with(**{key: entries})))


def test_ac_mcp_1_rejects_legacy_blocked_column_patterns_key(tmp_path):
    assert_config_unavailable(write_config(tmp_path, config_with(blocked_column_patterns=["name"])))


def test_ac_mcp_1_accepts_empty_sources(tmp_path):
    config = load_config(write_config(tmp_path, {"version": 1, "data_sources": {}}))

    assert config.data_sources == {}


def test_ac_mcp_11_shipped_configs_load_with_default_blocked_names():
    package = Path(__file__).resolve().parents[3] / "mcp" / "tag-data-privacy"
    example_path = package / "config.example.json"
    empty_path = package / "config.empty.json"
    assert example_path.is_file()
    assert empty_path.is_file()

    example = load_config(example_path)
    empty = load_config(empty_path)

    assert empty.data_sources == {}
    assert example.blocked_column_names == empty.blocked_column_names
    assert example.blocked_column_words == empty.blocked_column_words


def test_ac_mcp_1_rejects_missing_file_without_path_detail(tmp_path):
    assert_config_unavailable(tmp_path / "missing.json")


def test_ac_mcp_1_rejects_invalid_json_without_detail(tmp_path):
    path = tmp_path / "invalid.json"
    path.write_text("{", encoding="utf-8")

    assert_config_unavailable(path)


@pytest.mark.parametrize("encoding", ["utf-8", "utf-8-sig"])
def test_ac_mcp_1_loads_json_with_or_without_a_bom(tmp_path, encoding):
    path = tmp_path / "bom-config.json"
    path.write_text(json.dumps(config_with()), encoding=encoding)

    config = load_config(path)

    assert config.data_sources["sales"].connection_string_env == "TAG_DP_SALES_CONNECTION"


def test_ac_mcp_1_keeps_source_environment_value_resolution_outside_config(tmp_path, monkeypatch):
    monkeypatch.delenv("TAG_DP_SALES_CONNECTION", raising=False)
    config = load_config(write_config(tmp_path, config_with()))

    assert config.data_sources["sales"].connection_string_env == "TAG_DP_SALES_CONNECTION"


def test_ac_mcp_1_reason_codes_cover_section_8():
    assert {code.value for code in ReasonCode} == {
        "config_unavailable",
        "config_env_missing",
        "unknown_source",
        "unknown_table",
        "input_too_large",
        "input_invalid",
        "metadata_failed",
        "extract_not_found",
        "extract_too_large",
        "extract_unsupported",
        "blocked_column",
        "unknown_column",
        "pii_detected",
        "synthetic_not_found",
        "synthetic_query_failed",
        "budget_exceeded",
        "internal_error",
    }


def test_ac_mcp_1_denied_formats_code_and_optional_detail():
    assert str(Denied(ReasonCode.UNKNOWN_TABLE)) == "denied: unknown_table"
    assert str(Denied(ReasonCode.METADATA_FAILED, "stage=execute, sqlstate=none")) == (
        "denied: metadata_failed (stage=execute, sqlstate=none)"
    )
