import json
import os
import sys
from collections.abc import Sequence
from datetime import UTC, datetime
from pathlib import Path
from typing import Literal

from tag_data_privacy.domain.ports import AuditSink

_MAX_FILE_BYTES = 5 * 1024 * 1024


class StderrAuditSink:
    def write(
        self,
        *,
        tool: str,
        decision: Literal["allow", "deny"],
        reason: str,
        source: str | None,
    ) -> None:
        record = {
            "ts": datetime.now(UTC).isoformat(),
            "tool": tool,
            "decision": decision,
            "reason": reason,
            "source": source if source is not None else "unknown",
        }
        sys.stderr.write(f"{json.dumps(record, separators=(',', ':'))}\n")
        sys.stderr.flush()


class ObserveAuditSink:
    """Adds decisions to TAG Observe's local files, for its report and dashboard.

    Writes five fields: v, ts, tool, decision, reason. The source name stays out, because the user chose
    it. Follows Observe's own switches and never fails a call.
    """

    def __init__(self, profile: Path) -> None:
        self._folder = profile / "tag" / "observe"

    def write(
        self,
        *,
        tool: str,
        decision: Literal["allow", "deny"],
        reason: str,
        source: str | None,
    ) -> None:
        try:
            if os.environ.get("TAG_OBSERVE") == "off" or (self._folder / "disabled").exists():
                return
            # The hooks create the folder on their first event. Without it, TAG is not in this profile.
            if not self._folder.is_dir() or any(path.is_symlink() for path in (self._folder, self._folder.parent)):
                return
            now = datetime.now(UTC)
            path = self._folder / f"mcp-{now:%Y%m%d}.jsonl"
            if path.is_symlink() or (path.exists() and path.stat().st_size >= _MAX_FILE_BYTES):
                return
            record = {"v": 1, "ts": now.isoformat(), "tool": tool, "decision": decision, "reason": reason}
            with path.open("a", encoding="utf-8", newline="\n") as stream:
                stream.write(f"{json.dumps(record, separators=(',', ':'))}\n")
        except OSError:
            return


class CombinedAuditSink:
    """Writes each decision to every sink."""

    def __init__(self, sinks: Sequence[AuditSink]) -> None:
        self._sinks = tuple(sinks)

    def write(
        self,
        *,
        tool: str,
        decision: Literal["allow", "deny"],
        reason: str,
        source: str | None,
    ) -> None:
        for sink in self._sinks:
            sink.write(tool=tool, decision=decision, reason=reason, source=source)
