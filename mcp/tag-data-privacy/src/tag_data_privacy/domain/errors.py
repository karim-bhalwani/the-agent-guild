from enum import StrEnum


class ReasonCode(StrEnum):
    CONFIG_UNAVAILABLE = "config_unavailable"
    CONFIG_ENV_MISSING = "config_env_missing"
    UNKNOWN_SOURCE = "unknown_source"
    UNKNOWN_TABLE = "unknown_table"
    INPUT_TOO_LARGE = "input_too_large"
    INPUT_INVALID = "input_invalid"
    METADATA_FAILED = "metadata_failed"
    EXTRACT_NOT_FOUND = "extract_not_found"
    EXTRACT_TOO_LARGE = "extract_too_large"
    EXTRACT_UNSUPPORTED = "extract_unsupported"
    BLOCKED_COLUMN = "blocked_column"
    UNKNOWN_COLUMN = "unknown_column"
    PII_DETECTED = "pii_detected"
    SYNTHETIC_NOT_FOUND = "synthetic_not_found"
    SYNTHETIC_QUERY_FAILED = "synthetic_query_failed"
    BUDGET_EXCEEDED = "budget_exceeded"
    INTERNAL_ERROR = "internal_error"


class Denied(Exception):
    def __init__(self, code: ReasonCode, detail: str | None = None) -> None:
        self.code = code
        self.detail = detail
        super().__init__(str(self))

    def __str__(self) -> str:
        message = f"denied: {self.code.value}"
        if self.detail is not None:
            message += f" ({self.detail})"
        return message
