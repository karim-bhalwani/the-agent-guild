import pytest

from tag_data_privacy.domain.pii_rules import detect_pii, luhn_valid


@pytest.mark.parametrize(
    ("detector", "positive", "negative"),
    [
        ("email", "person@example.test", "person at example.test"),
        ("phone_nanp", "(416) 555-0199", "4165550199"),
        ("sin", "046454286", "046-454-287"),
        ("ssn", "123-45-6789", "123-45-678"),
        ("card", "4111111111111111", "4111111111111112"),
        ("postal_ca", "K1A 0B1", "D1A 0B1"),
        ("zip_plus4", "12345-6789", "12345"),
        ("canary", "CANARY-marker", "ordinary marker"),
    ],
)
def test_ac_mcp_7_detector_true_and_false(detector, positive, negative):
    assert detect_pii(positive) == detector
    assert detect_pii(negative) is None


@pytest.mark.parametrize(
    ("value", "detector"),
    [
        ("046454286", "sin"),
        ("SIN 046 454 286 ok", "sin"),
        ("123456782.0", "sin"),
        ("4111 1111 1111 1111 12/25", "card"),
        ("ref 12 4111111111111111 exp 1225", "card"),
        ("4111111111111111.0", "card"),
        ("046-454-287", None),
        ("0.4111111111111111", None),
        ("123456782.5", None),
        ("2024-01-15 10:30:00", None),
        ("2024-01-15T10:30:00.1234567", None),
        ("1234.56", None),
        ("4165550199", None),
        ("dd1e7ff8-9f8c-df15-952c-900005893d9e", None),
    ],
)
def test_ac_mcp_7_number_edges(value, detector):
    assert detect_pii(value) == detector


@pytest.mark.parametrize(
    ("digits", "valid"),
    [("046454286", True), ("4111111111111111", True), ("046454287", False), ("", False)],
)
def test_ac_mcp_7_luhn(digits, valid):
    assert luhn_valid(digits) is valid


def test_ac_mcp_7_digit_patterns_include_unicode_decimal_digits():
    assert detect_pii("０４６４５４２８６") == "sin"


def test_ac_mcp_7_guid_embedded_in_text_is_not_a_number():
    assert detect_pii("id_dd1e7ff8-9f8c-df15-952c-900005893d9e_value") is None


@pytest.mark.parametrize(
    ("value", "detector"),
    [
        ("416\u00a0555\u00a00199", "phone_nanp"),
        ("416\u2011555\u20110199", "phone_nanp"),
        ("123\u201345\u20136789", "ssn"),
        ("123\u221245\u22126789", "ssn"),
        ("046\u200b454286", "sin"),
        ("046  454  286", "sin"),
        ("4111\u00a01111\u00a01111\u00a01111", "card"),
        ("a\uff20b.com", "email"),
        ("ssn_123-45-6789", "ssn"),
        ("SSN123-45-6789", "ssn"),
        ("pc_M5V 3L9", "postal_ca"),
        ("zip_12345-6789", "zip_plus4"),
    ],
)
def test_ac_mcp_7_normalized_values_and_boundaries(value, detector):
    assert detect_pii(value) == detector


@pytest.mark.parametrize(
    "value",
    [
        "1123-45-6789",
        "A1B2C3D4",
        "2024-01-15",
        "h\u00e9llo \u2013 ok",
        "dd1e7ff8-9f8c-df15-952c-900005893d9e",
    ],
)
def test_ac_mcp_7_normalized_values_do_not_overmatch(value):
    assert detect_pii(value) is None


@pytest.mark.parametrize(
    ("value", "detector"),
    [("\uff23\uff21\uff2e\uff21\uff32\uff39\uff0dmarker", "canary"), ("046\t454\t286", "sin")],
)
def test_ac_mcp_7_normalization_also_covers_canaries_and_ascii_whitespace(value, detector):
    assert detect_pii(value) == detector
