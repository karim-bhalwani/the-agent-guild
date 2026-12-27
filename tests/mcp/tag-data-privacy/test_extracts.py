import os
import subprocess
from dataclasses import replace

import pytest

from tag_data_privacy.audit import StderrAuditSink
from tag_data_privacy.domain.config import Config, ExtractsConfig, MetadataConfig, SyntheticConfig, load_config
from tag_data_privacy.domain.errors import Denied
from tag_data_privacy.domain.extract_check import check_extract
from tag_data_privacy.service import Service


@pytest.fixture
def extract_service(tmp_path):
    config = Config(
        version=1,
        data_sources={},
        metadata=MetadataConfig(),
        extracts=ExtractsConfig(),
        synthetic=SyntheticConfig(),
        blocked_column_names=("sensitive_header",),
        blocked_column_words=(),
        max_calls_per_process=100,
    )
    return Service(config, StderrAuditSink(), config_dir=tmp_path)


@pytest.fixture
def default_extract_service(tmp_path):
    config_path = tmp_path / "config.json"
    config_path.write_text('{"version":1,"data_sources":{}}', encoding="utf-8")
    return Service(load_config(config_path), StderrAuditSink(), config_dir=tmp_path)


@pytest.mark.parametrize(
    "header", ["MemberID", "Member ID", "member-id", "member_id", "ClaimID", "National ID", "SIN "]
)
def test_ac_mcp_7_default_blocked_headers(default_extract_service, tmp_path, header):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "sample.csv").write_text(f"{header}\nsafe\n", encoding="utf-8")

    with pytest.raises(Denied) as caught:
        default_extract_service.read_extract("sample.csv")

    assert str(caught.value) == "denied: blocked_column (column=1)"


def test_ac_mcp_7_unrelated_header_is_not_blocked(default_extract_service, tmp_path):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "sample.csv").write_text("remember\nsafe\n", encoding="utf-8")

    assert default_extract_service.read_extract("sample.csv")["rows"] == [["safe"]]


def test_ac_mcp_16_word_edges_allow_class_number(default_extract_service, tmp_path):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "sample.csv").write_text("class_number\nsafe\n", encoding="utf-8")

    assert default_extract_service.read_extract("sample.csv")["rows"] == [["safe"]]


def test_ac_mcp_16_punctuation_splits_blocked_header_words(default_extract_service, tmp_path):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "sample.csv").write_text("Member.ID\nsafe\n", encoding="utf-8")

    with pytest.raises(Denied) as caught:
        default_extract_service.read_extract("sample.csv")

    assert str(caught.value) == "denied: blocked_column (column=1)"


@pytest.mark.parametrize(
    "content",
    [
        b"id,v\n1,046\x00454286\n",
        b"id,\x01v\n1,safe\n",
        b"id,v\n1,safe\xc2\x85text\n",
    ],
)
def test_ac_mcp_7_control_characters_are_unsupported(extract_service, tmp_path, content):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "sample.csv").write_bytes(content)

    with pytest.raises(Denied) as caught:
        extract_service.read_extract("sample.csv")

    assert str(caught.value) == "denied: extract_unsupported"


def test_ac_mcp_7_allowed_controls_and_unicode_are_returned_unchanged(extract_service, tmp_path):
    folder = tmp_path / "extracts"
    folder.mkdir()
    rows = [["h\u00e9llo \u2013 ok", "safe\u00a0text", "safe\tline\r\nnext"]]
    (folder / "sample.csv").write_text(
        'alpha,beta,gamma\n"h\u00e9llo \u2013 ok",safe\u00a0text,"safe\tline\r\nnext"\n',
        encoding="utf-8",
        newline="",
    )

    assert extract_service.read_extract("sample.csv")["rows"] == rows


def test_ac_mcp_7_extract_scans_all_rows_and_returns_selected_columns():
    actual = check_extract(
        ["alpha", "beta"],
        iter([["one", "two"], ["three", "four"]]),
        (),
        (),
        2,
        1,
        ["beta", "alpha", "beta"],
    )

    assert actual == (["beta", "alpha"], 2, [["two", "one"]])


@pytest.mark.parametrize(
    ("value", "detector"),
    [
        ("person@example.test", "email"),
        ("(416) 555-0199", "phone_nanp"),
        ("046454286", "sin"),
        ("123-45-6789", "ssn"),
        ("4111111111111111", "card"),
        ("K1A 0B1", "postal_ca"),
        ("12345-6789", "zip_plus4"),
        ("CANARY-marker", "canary"),
    ],
)
def test_ac_mcp_7_detects_each_value_beyond_limit(value, detector):
    with pytest.raises(Denied) as caught:
        check_extract(["alpha", "beta"], [["safe", "ok"], ["safe", value]], (), (), 10, 1, None)

    assert str(caught.value) == f"denied: pii_detected (column=2, detector={detector})"
    assert value not in str(caught.value)


@pytest.mark.parametrize(
    ("header", "rows", "patterns", "maximum", "requested", "expected"),
    [
        ([], [], (), 10, None, "denied: extract_unsupported"),
        (["alpha", ""], [], (), 10, None, "denied: extract_unsupported"),
        (["alpha", " ALPHA "], [], (), 10, None, "denied: extract_unsupported"),
        (["alpha;beta"], [], (), 10, None, "denied: extract_unsupported"),
        (["person@example.test"], [], ("person",), 10, None, "denied: pii_detected (column=1, detector=email)"),
        (["blocked"], [], ("block",), 10, None, "denied: blocked_column (column=1)"),
        (["alpha"], [["one"], ["two"]], (), 1, None, "denied: extract_too_large"),
        (["alpha", "beta"], [["one"]], (), 10, None, "denied: extract_unsupported"),
        (["alpha"], [["person@example.test"]], (), 10, ["missing"], "denied: pii_detected (column=1, detector=email)"),
        (["alpha"], [["one"]], (), 10, ["missing"], "denied: unknown_column"),
    ],
)
def test_ac_mcp_7_failure_order(header, rows, patterns, maximum, requested, expected):
    with pytest.raises(Denied) as caught:
        check_extract(header, rows, patterns, (), maximum, 1, requested)

    assert str(caught.value) == expected


def test_ac_mcp_8_service_reads_bom_and_multiline_csv(extract_service, tmp_path):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "sample.csv").write_bytes(b'\xef\xbb\xbfalpha,beta\r\none,"two\r\nlines"\r\nthree,four\r\n')

    assert extract_service.list_extracts() == {"extracts": [{"name": "sample.csv", "bytes": 45}]}
    assert extract_service.read_extract("sample.csv", limit=1) == {
        "name": "sample.csv",
        "columns": ["alpha", "beta"],
        "total_rows": 2,
        "rows": [["one", "two\r\nlines"]],
    }


@pytest.mark.parametrize(
    ("limit", "columns", "expected_columns", "expected_rows"),
    [
        (0, None, ["alpha", "beta"], []),
        (-5, None, ["alpha", "beta"], []),
        (500, [], ["alpha", "beta"], [["one", "two"], ["three", "four"]]),
        (50, ["beta", "alpha", "beta"], ["beta", "alpha"], [["two", "one"], ["four", "three"]]),
    ],
)
def test_ac_mcp_8_limit_and_column_selection(
    extract_service, tmp_path, limit, columns, expected_columns, expected_rows
):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "sample.csv").write_text("alpha,beta\none,two\nthree,four\nfive,six\n", encoding="utf-8")
    extract_service.config = replace(extract_service.config, extracts=ExtractsConfig(max_rows_returned=2))

    result = extract_service.read_extract("sample.csv", limit, columns)

    assert result.get("columns") == expected_columns
    assert result.get("rows") == expected_rows
    assert result.get("total_rows") == 3


@pytest.mark.parametrize(
    ("content", "columns", "expected"),
    [
        (b"", None, "denied: extract_unsupported"),
        (b"alpha,beta\none\n", None, "denied: extract_unsupported"),
        (b"alpha,alpha\n", None, "denied: extract_unsupported"),
        (b"alpha,\n", None, "denied: extract_unsupported"),
        (b"alpha;beta\none;two\n", None, "denied: extract_unsupported"),
        (b"alpha\tbeta\none\ttwo\n", None, "denied: extract_unsupported"),
        (b"alpha|beta\none|two\n", None, "denied: extract_unsupported"),
        (b'alpha,beta\n"unclosed,two\n', None, "denied: extract_unsupported"),
        (b"alpha,beta\none,two\nthree,\xff\n", None, "denied: extract_unsupported"),
        (b"alpha\n" + b"x" * 10_001 + b"\n", None, "denied: extract_unsupported"),
        (b"person@example.test\n", None, "denied: pii_detected (column=1, detector=email)"),
        (b"sensitive_header\n", None, "denied: blocked_column (column=1)"),
        (b"person@example.test\n", ["missing"], "denied: pii_detected (column=1, detector=email)"),
        (b"alpha\none\n", ["missing"], "denied: unknown_column"),
        (b"alpha,beta\none\nperson@example.test,two\n", None, "denied: extract_unsupported"),
        (b"alpha,beta\nperson@example.test,two\none\n", None, "denied: pii_detected (column=1, detector=email)"),
    ],
)
def test_ac_mcp_8_file_denials_are_safe(extract_service, tmp_path, capfd, content, columns, expected):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "sample.csv").write_bytes(content)

    with pytest.raises(Denied) as caught:
        extract_service.read_extract("sample.csv", columns=columns)

    text = str(caught.value)
    stderr = capfd.readouterr().err
    assert text == expected
    for secret in ("person@example.test", "sensitive_header", "alpha", "beta", "three", str(tmp_path), "sample.csv"):
        assert secret not in text
        assert secret not in stderr


@pytest.mark.parametrize(
    "name", ["..\\x.csv", "../x.csv", "x.txt", "x.csv\n", "sub/x.csv", "CON.csv", "d.csv", "missing.csv"]
)
def test_ac_mcp_8_invalid_or_missing_names_are_hidden(extract_service, tmp_path, capfd, name):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "d.csv").mkdir()

    with pytest.raises(Denied) as caught:
        extract_service.read_extract(name)

    assert str(caught.value) == "denied: extract_not_found"
    assert str(tmp_path) not in capfd.readouterr().err


def test_ac_mcp_8_file_and_scan_limits(extract_service, tmp_path, capfd):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "sample.csv").write_text("alpha\none\ntwo\n", encoding="utf-8")
    extract_service.config = replace(extract_service.config, extracts=ExtractsConfig(max_file_bytes=1, max_scan_rows=2))
    with pytest.raises(Denied) as too_many_bytes:
        extract_service.read_extract("sample.csv")

    extract_service.config = replace(
        extract_service.config, extracts=ExtractsConfig(max_file_bytes=100, max_scan_rows=2)
    )
    assert extract_service.read_extract("sample.csv")["total_rows"] == 2
    (folder / "sample.csv").write_text("alpha\none\ntwo\nthree\n", encoding="utf-8")
    with pytest.raises(Denied) as too_many_rows:
        extract_service.read_extract("sample.csv")
    assert str(too_many_bytes.value) == str(too_many_rows.value) == "denied: extract_too_large"
    stderr = capfd.readouterr().err
    for secret in ("alpha", "one", "two", "three", "sample.csv", str(tmp_path)):
        assert secret not in str(too_many_bytes.value)
        assert secret not in str(too_many_rows.value)
        assert secret not in stderr


def test_ac_mcp_7_pii_precedes_later_invalid_utf8(extract_service, tmp_path, capfd):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "sample.csv").write_bytes(b"alpha\nperson@example.test\n\xff\n")

    with pytest.raises(Denied) as caught:
        extract_service.read_extract("sample.csv")

    assert str(caught.value) == "denied: pii_detected (column=1, detector=email)"
    assert "person@example.test" not in capfd.readouterr().err


@pytest.mark.parametrize(
    ("value", "detector"),
    [
        ("person@example.test", "email"),
        ("(416) 555-0199", "phone_nanp"),
        ("046454286", "sin"),
        ("123-45-6789", "ssn"),
        ("4111111111111111", "card"),
        ("K1A 0B1", "postal_ca"),
        ("12345-6789", "zip_plus4"),
        ("CANARY-marker", "canary"),
    ],
)
def test_ac_mcp_8_service_scans_past_limit_without_leaks(extract_service, tmp_path, capfd, value, detector):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "sample.csv").write_text(f"alpha,beta\nsafe,ok\nsafe,{value}\n", encoding="utf-8")

    with pytest.raises(Denied) as caught:
        extract_service.read_extract("sample.csv", limit=1)

    captured = capfd.readouterr()
    assert str(caught.value) == f"denied: pii_detected (column=2, detector={detector})"
    for secret in (value, "alpha", "beta", str(tmp_path), "sample.csv"):
        assert secret not in str(caught.value)
        assert secret not in captured.err
    assert captured.out == ""


def test_ac_mcp_8_uppercase_extension_and_header_only(extract_service, tmp_path):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "X.CSV").write_text("\nalpha,beta\n\n", encoding="utf-8")

    assert extract_service.read_extract("X.CSV", columns=[]) == {
        "name": "X.CSV",
        "columns": ["alpha", "beta"],
        "total_rows": 0,
        "rows": [],
    }


def test_ac_mcp_8_extract_names_are_ascii_only(extract_service, tmp_path, capfd):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "K.csv").write_text("alpha\nsafe\n", encoding="utf-8")

    with pytest.raises(Denied) as caught:
        extract_service.read_extract("K.csv")

    assert str(caught.value) == "denied: extract_not_found"
    assert extract_service.list_extracts() == {"extracts": []}
    assert str(tmp_path) not in capfd.readouterr().err


def test_ac_mcp_8_absolute_path_is_refused(extract_service, tmp_path, capfd):
    folder = tmp_path / "extracts"
    folder.mkdir()
    path = folder / "sample.csv"
    path.write_text("alpha\nsafe\n", encoding="utf-8")

    with pytest.raises(Denied) as caught:
        extract_service.read_extract(str(path))

    assert str(caught.value) == "denied: extract_not_found"
    assert str(tmp_path) not in capfd.readouterr().err


def test_ac_mcp_7_pii_header_precedes_blocked_header(extract_service, tmp_path, capfd):
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "sample.csv").write_text("person@example.test\n", encoding="utf-8")
    extract_service.config = replace(extract_service.config, blocked_column_names=("person",))

    with pytest.raises(Denied) as caught:
        extract_service.read_extract("sample.csv")

    assert str(caught.value) == "denied: pii_detected (column=1, detector=email)"
    assert "person@example.test" not in capfd.readouterr().err


def test_ac_mcp_8_extracts_use_audit_budget_and_input_limits(extract_service, tmp_path, capfd):
    extract_service.config = replace(extract_service.config, max_calls_per_process=3)
    assert extract_service.list_extracts() == {"extracts": []}
    with pytest.raises(Denied, match="input_too_large"):
        extract_service.read_extract("x" * 201)
    with pytest.raises(Denied, match="input_too_large"):
        extract_service.read_extract("sample.csv", columns=["x"] * 51)
    with pytest.raises(Denied, match="budget_exceeded"):
        extract_service.list_extracts()

    captured = capfd.readouterr()
    assert captured.out == ""
    assert str(tmp_path) not in captured.err
    assert "sample.csv" not in captured.err
    assert captured.err.count('"source":"unknown"') == 4


def test_ac_mcp_8_refuses_symlink_file(extract_service, tmp_path, capfd):
    folder = tmp_path / "extracts"
    folder.mkdir()
    target = tmp_path / "outside.csv"
    target.write_text("alpha\none\n", encoding="utf-8")
    try:
        (folder / "link.csv").symlink_to(target)
    except OSError as error:
        if os.name == "nt" and getattr(error, "winerror", None) in {5, 1314}:
            pytest.skip("File symlink creation is not permitted on this Windows host")
        raise

    with pytest.raises(Denied) as caught:
        extract_service.read_extract("link.csv")
    assert str(caught.value) == "denied: extract_not_found"
    assert extract_service.list_extracts() == {"extracts": []}
    assert str(tmp_path) not in capfd.readouterr().err


def test_ac_mcp_8_refuses_junction_folder(extract_service, tmp_path, capfd):
    if os.name != "nt":
        pytest.skip("Windows junctions are unavailable on this platform")
    target = tmp_path / "outside"
    target.mkdir()
    (target / "sample.csv").write_text("alpha\none\n", encoding="utf-8")
    result = subprocess.run(
        ["cmd", "/c", "mklink", "/J", str(tmp_path / "extracts"), str(target)],
        capture_output=True,
        check=False,
    )
    assert result.returncode == 0

    with pytest.raises(Denied) as caught:
        extract_service.read_extract("sample.csv")
    assert str(caught.value) == "denied: extract_not_found"
    assert str(tmp_path) not in capfd.readouterr().err
