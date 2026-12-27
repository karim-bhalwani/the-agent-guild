"""Supported schema versions for installed pipeline artifacts."""

from __future__ import annotations

SUPPORTED_SCHEMA_VERSIONS: dict[str, set[int]] = {
    "SPEC.md": {1},
    "SESSION_STATE.md": {1, 2},
    "PROJECT_CONTEXT.md": {1},
    "verification_result": {1},
    "hook_log": {1, 2},
    "artifact_event": {1, 2},
}

CURRENT_SCHEMA_VERSIONS: dict[str, int] = {name: max(versions) for name, versions in SUPPORTED_SCHEMA_VERSIONS.items()}


def is_supported(artifact: str, version: int) -> bool:
    """Return whether an artifact schema version is supported."""
    return version in SUPPORTED_SCHEMA_VERSIONS.get(artifact, set())
