import ast
from pathlib import Path
from time import perf_counter

import pytest

from tag_data_privacy.audit import StderrAuditSink
from tag_data_privacy.domain import column_names
from tag_data_privacy.domain.column_names import BlockedColumnMatcher, split_words
from tag_data_privacy.domain.config import load_config
from tag_data_privacy.domain.errors import Denied
from tag_data_privacy.service import Service


@pytest.mark.parametrize(
    ("header", "blocked"),
    [
        *[
            (name, True)
            for name in [
                "MemberID",
                "member_id",
                "Member ID",
                "MEMBERID",
                "memberIDs",
                "newmember_id",
                "member_idnum",
                "Member.ID",
                "Member  ID",
                "Member/ID",
                "FullName",
                "CUSTNAME",
                "CUSTNAME1",
                "product_name",
                "e-mail",
                "E_Mail",
                "eMail",
                "EMAILADDR",
                "D.O.B.",
                "dateofbirth",
                "PATIENTDOB",
                "EMPSSN",
                "S.S.N",
                "SIN",
                "cust_sin",
                "SINNumber",
                "sin1",
                "S.I.N.",
                "NationalID",
                "National Id No",
                "ZipCode",
                "postalCode",
                "home_phone2",
                "ClaimID",
                "CLASSNUMBER",
                "tournament",
                "Na\u200bme",
                "\uff2eame",
            ]
        ],
        *[
            (name, False)
            for name in [
                "class_number",
                "ClassNumber",
                "basin",
                "resin",
                "business",
                "single",
                "since",
                "region",
                "amount",
                "order_date",
                "status",
                "quantity",
                "member_count",
                "claim_amount",
                "is_national",
                "id",
                "grid",
                "using",
                "cosine",
                "CUSTSIN",
            ]
        ],
    ],
)
def test_ac_mcp_16_default_column_names(tmp_path, header, blocked):
    config_path = tmp_path / "config.json"
    config_path.write_text('{"version":1,"data_sources":{}}', encoding="utf-8")
    folder = tmp_path / "extracts"
    folder.mkdir()
    (folder / "example.csv").write_text(f"{header}\nsafe\n", encoding="utf-8")
    service = Service(load_config(config_path), StderrAuditSink(), config_dir=tmp_path)
    if blocked:
        with pytest.raises(Denied) as caught:
            service.read_extract("example.csv")
        assert str(caught.value) == "denied: blocked_column (column=1)"
    else:
        assert service.read_extract("example.csv")["rows"] == [["safe"]]


@pytest.mark.parametrize(
    ("name", "expected"),
    [
        ("MemberID", ("member", "id")),
        ("SSNNumber", ("ssn", "number")),
        ("address2", ("address", "2")),
    ],
)
def test_ac_mcp_16_split_words(name, expected):
    assert split_words(name) == expected


def test_ac_mcp_16_long_name_finishes_within_one_second():
    matcher = BlockedColumnMatcher(("name", "member id"), ("sin",))
    start = perf_counter()
    assert not matcher.is_blocked("a" * 10_000)
    assert perf_counter() - start < 1


def test_ac_mcp_16_column_names_never_imports_regex():
    tree = ast.parse(Path(column_names.__file__).read_text(encoding="utf-8"))
    imports = [
        alias.name.split(".")[0] for node in ast.walk(tree) if isinstance(node, ast.Import) for alias in node.names
    ]
    imports.extend(
        node.module.split(".")[0] for node in ast.walk(tree) if isinstance(node, ast.ImportFrom) and node.module
    )
    assert "re" not in imports
