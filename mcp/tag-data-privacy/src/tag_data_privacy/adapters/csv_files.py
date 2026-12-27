import csv
import os
import re
from pathlib import Path

from tag_data_privacy.domain.config import ExtractsConfig
from tag_data_privacy.domain.errors import Denied, ReasonCode
from tag_data_privacy.domain.extract_check import check_extract

_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9 _.-]{0,120}\.csv", re.IGNORECASE | re.ASCII)
_RESERVED = re.compile(r"(?:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\..*)?", re.IGNORECASE)
_MAX_EXTRACTS = 2_000


def _folder(config_dir: Path) -> Path:
    folder = config_dir / "extracts"
    try:
        if folder.is_symlink() or folder.is_junction():
            raise Denied(ReasonCode.EXTRACT_NOT_FOUND)
        folder.mkdir(parents=True, exist_ok=True)
        if folder.is_symlink() or folder.is_junction() or not folder.is_dir():
            raise Denied(ReasonCode.EXTRACT_NOT_FOUND)
    except OSError:
        raise Denied(ReasonCode.EXTRACT_NOT_FOUND) from None
    return folder


def _valid_file(path: Path) -> bool:
    return (
        _NAME.fullmatch(path.name) is not None
        and _RESERVED.fullmatch(path.name) is None
        and not path.is_symlink()
        and not path.is_junction()
        and path.is_file()
    )


def list_extracts(config_dir: Path) -> dict[str, object]:
    """List valid top-level extract files without opening them."""
    try:
        files = sorted((path for path in _folder(config_dir).iterdir() if _valid_file(path)), key=lambda p: p.name)
        entries = [{"name": path.name, "bytes": path.stat().st_size} for path in files[:_MAX_EXTRACTS]]
    except OSError:
        raise Denied(ReasonCode.EXTRACT_NOT_FOUND) from None
    result: dict[str, object] = {"extracts": entries}
    if len(files) > _MAX_EXTRACTS:
        result["truncated"] = True
    return result


def read_extract(
    config_dir: Path,
    name: str,
    limit: int,
    columns: list[str] | None,
    settings: ExtractsConfig,
    blocked_names: tuple[str, ...],
    blocked_words: tuple[str, ...],
) -> dict[str, object]:
    """Read and validate a single extract in one pass."""
    try:
        path = next(
            (entry for entry in _folder(config_dir).iterdir() if entry.name == name and _valid_file(entry)),
            None,
        )
        if path is None:
            raise Denied(ReasonCode.EXTRACT_NOT_FOUND)
        stream = path.open("r", encoding="utf-8-sig", errors="surrogateescape", newline="")
    except OSError:
        raise Denied(ReasonCode.EXTRACT_NOT_FOUND) from None

    try:
        with stream:
            if os.fstat(stream.fileno()).st_size > settings.max_file_bytes:
                raise Denied(ReasonCode.EXTRACT_TOO_LARGE)
            reader = csv.reader(stream, strict=True)
            rows = (row for row in reader if row)
            header = next(rows, [])
            result_columns, total_rows, kept_rows = check_extract(
                header,
                rows,
                blocked_names,
                blocked_words,
                settings.max_scan_rows,
                min(max(limit, 0), settings.max_rows_returned),
                columns,
            )
    except (UnicodeError, csv.Error, OSError):
        raise Denied(ReasonCode.EXTRACT_UNSUPPORTED) from None
    return {"name": name, "columns": result_columns, "total_rows": total_rows, "rows": kept_rows}
