import re
from collections.abc import Iterable

from tag_data_privacy.domain.column_names import BlockedColumnMatcher
from tag_data_privacy.domain.errors import Denied, ReasonCode
from tag_data_privacy.domain.pii_rules import detect_pii

_MAX_CELL_LENGTH = 10_000
_DISALLOWED_CONTROL = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]")


def _check_values(cells: list[str]) -> None:
    for position, value in enumerate(cells, start=1):
        if (
            len(value) > _MAX_CELL_LENGTH
            or _DISALLOWED_CONTROL.search(value)
            or (not value.isascii() and any("\udc80" <= character <= "\udcff" for character in value))
        ):
            raise Denied(ReasonCode.EXTRACT_UNSUPPORTED)
        detector = detect_pii(value)
        if detector is not None:
            raise Denied(ReasonCode.PII_DETECTED, f"column={position}, detector={detector}")


def check_extract(
    header: list[str],
    rows: Iterable[list[str]],
    blocked_names: tuple[str, ...],
    blocked_words: tuple[str, ...],
    max_scan_rows: int,
    keep_rows: int,
    requested_columns: list[str] | None,
) -> tuple[list[str], int, list[list[str]]]:
    """Check a header and row stream before returning selected rows."""
    normalized = [column.strip().casefold() for column in header]
    if (
        not header
        or any(not name for name in normalized)
        or len(set(normalized)) != len(header)
        or (len(header) == 1 and any(delimiter in header[0] for delimiter in ";|\t"))
    ):
        raise Denied(ReasonCode.EXTRACT_UNSUPPORTED)
    _check_values(header)
    matcher = BlockedColumnMatcher(blocked_names, blocked_words)
    for position, name in enumerate(header, start=1):
        if matcher.is_blocked(name):
            raise Denied(ReasonCode.BLOCKED_COLUMN, f"column={position}")

    selected = list(dict.fromkeys(requested_columns)) if requested_columns else header.copy()
    unknown = any(column not in header for column in selected)
    indices = [] if unknown else [header.index(column) for column in selected]
    kept: list[list[str]] = []
    total = 0
    for row in rows:
        total += 1
        if total > max_scan_rows:
            raise Denied(ReasonCode.EXTRACT_TOO_LARGE)
        if len(row) != len(header):
            raise Denied(ReasonCode.EXTRACT_UNSUPPORTED)
        _check_values(row)
        if len(kept) < keep_rows:
            kept.append([row[index] for index in indices])
    if unknown:
        raise Denied(ReasonCode.UNKNOWN_COLUMN)
    return selected, total, kept
