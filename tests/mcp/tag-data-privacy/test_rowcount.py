import pytest

from tag_data_privacy.domain.rowcount import round_rowcount


@pytest.mark.parametrize(
    ("value", "expected"),
    [(0, 0), (7, 7), (99, 99), (125, 130), (995, 1_000), (123_456, 120_000)],
)
def test_ac_mcp_4_rounds_row_counts_to_two_significant_figures(value, expected):
    assert round_rowcount(value) == expected
