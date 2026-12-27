import json
from collections import Counter
from pathlib import Path

import pytest

from tag_data_privacy.domain.column_names import BlockedColumnMatcher
from tag_data_privacy.domain.config import load_config
from tag_data_privacy.domain.pii_rules import detect_pii

EXAMPLES = json.loads(Path(__file__).with_name("personal_data_examples.json").read_text(encoding="utf-8"))


@pytest.fixture
def matcher(tmp_path):
    config_path = tmp_path / "config.json"
    config_path.write_text('{"version":1,"data_sources":{}}', encoding="utf-8")
    config = load_config(config_path)
    return BlockedColumnMatcher(config.blocked_column_names, config.blocked_column_words)


@pytest.mark.parametrize(
    ("group", "entry"),
    [(group, entry) for group, entries in EXAMPLES.items() for entry in entries],
)
def test_ac_mcp_16_personal_data_examples(group, entry, matcher):
    if entry["kind"] == "column":
        assert matcher.is_blocked(entry["text"]) is (group == "must_catch")
    else:
        detector = detect_pii(entry["text"])
        assert detector == (entry["detector"] if group == "must_catch" else None)


def test_ac_mcp_16_examples_are_nonempty_unique_and_well_formed():
    assert set(EXAMPLES) == {"must_catch", "must_allow", "known_gap"}
    seen = set()
    for group, entries in EXAMPLES.items():
        assert entries
        for entry in entries:
            assert entry["kind"] in {"column", "cell"}
            assert entry["text"] and entry["note"]
            if group == "must_catch" and entry["kind"] == "cell":
                assert entry["detector"]
            key = (entry["kind"], entry["text"])
            assert key not in seen
            seen.add(key)

    caught = EXAMPLES["must_catch"]
    allowed = EXAMPLES["must_allow"]
    assert sum(entry["kind"] == "column" for entry in caught) >= 10
    assert sum(entry["kind"] == "column" for entry in allowed) >= 10
    assert sum(entry["kind"] == "cell" for entry in allowed) >= 15
    detectors = Counter(entry["detector"] for entry in caught if entry["kind"] == "cell")
    for detector in ("email", "phone_nanp", "sin", "ssn", "card", "postal_ca", "zip_plus4"):
        assert detectors[detector] >= 3
    assert detectors["canary"] >= 2
