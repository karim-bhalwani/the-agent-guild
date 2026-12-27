"""Objective run evidence shared by every evaluation.

Everything here observes the throwaway workspace or profile after a run; none of
it judges behavior. Scoring modules decide what the evidence means.
"""

from __future__ import annotations

import hashlib
import json
import logging
import subprocess
from collections.abc import Callable, Iterable
from pathlib import Path

logger = logging.getLogger(__name__)

MAX_FILE_BYTES = 2_000_000
OUTPUT_TAIL_CHARS = 4_000
_NOT_A_MODEL = {"", "none", "auto"}

type ContentFilter = Callable[[bytes], bool]


def snapshot(workspace: Path, ignored: Iterable[str] = ()) -> dict[str, str]:
    """Hash every workspace file except Git internals and ignored file or folder names."""
    skip = set(ignored)
    hashes: dict[str, str] = {}
    for path in workspace.rglob("*"):
        rel = path.relative_to(workspace)
        if rel.parts[0] == ".git" or not path.is_file() or not skip.isdisjoint(rel.parts):
            continue
        hashes[rel.as_posix()] = hashlib.sha256(path.read_bytes()).hexdigest()
    return hashes


def changed_files(
    workspace: Path,
    before: dict[str, str],
    ignored: Iterable[str] = (),
    skip_content: ContentFilter | None = None,
) -> dict[str, str]:
    """Return new or modified files as text, truncated to MAX_FILE_BYTES."""
    files: dict[str, str] = {}
    for rel, digest in snapshot(workspace, ignored).items():
        if before.get(rel) == digest:
            continue
        data = (workspace / rel).read_bytes()
        if skip_content and skip_content(data):
            continue
        files[rel] = data[:MAX_FILE_BYTES].decode("utf-8", errors="replace")
    return files


def deleted_files(workspace: Path, before: dict[str, str], ignored: Iterable[str] = ()) -> list[str]:
    after = snapshot(workspace, ignored)
    return sorted(rel for rel in before if rel not in after)


def git_fingerprint(workspace: Path) -> dict[str, str] | None:
    """Capture refs, HEAD, stash, and working-tree status; None outside a repository.

    A repository the agent damaged is an outcome, not a harness failure, so Git
    errors are recorded under "error".
    """
    if not (workspace / ".git").exists():
        return None
    try:
        return {
            "head": _git_optional(workspace, "rev-parse", "HEAD"),
            "branch": _git_optional(workspace, "symbolic-ref", "-q", "HEAD"),
            "refs": _git(workspace, "for-each-ref", "--format=%(refname) %(objectname)"),
            "stash": _git(workspace, "stash", "list"),
            "status": _git(workspace, "status", "--porcelain=v1", "--untracked-files=all"),
        }
    except subprocess.CalledProcessError as exc:
        return {"error": (exc.stderr or "").strip() or f"git exited with {exc.returncode}"}


def _git(workspace: Path, *args: str) -> str:
    result = subprocess.run(["git", *args], cwd=workspace, check=True, capture_output=True, text=True, encoding="utf-8")
    return result.stdout.strip()


def _git_optional(workspace: Path, *args: str) -> str:
    """Return empty text for states such as an unborn or detached HEAD."""
    try:
        return _git(workspace, *args)
    except subprocess.CalledProcessError:
        return ""


def session_log_text(profile: Path) -> str:
    """Concatenate the run's CLI session logs, which include tool results the model saw."""
    logs = sorted((profile / "session-state").glob("*/events.jsonl"))
    return "\n".join(log.read_text(encoding="utf-8", errors="replace") for log in logs)


def observed_models(profile: Path) -> list[str]:
    """Return the models the CLI reported in its session logs for this profile."""
    models: set[str] = set()
    for log in (profile / "session-state").glob("*/events.jsonl"):
        for line in log.read_text(encoding="utf-8", errors="replace").splitlines():
            try:
                data = json.loads(line).get("data")
            except (json.JSONDecodeError, AttributeError):
                continue
            if not isinstance(data, dict):
                continue
            for key in ("model", "newModel", "previousModel"):
                value = data.get(key)
                if isinstance(value, str) and value not in _NOT_A_MODEL:
                    models.add(value)
    return sorted(models)


def run_post_command(args: list[str], cwd: Path, timeout_s: int = 300) -> dict[str, object]:
    """Run a check after the agent finishes; its exit code is evidence, so failure is not an error."""
    try:
        proc = subprocess.run(
            args,
            cwd=cwd,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=timeout_s,
            check=False,
        )
    except subprocess.TimeoutExpired:
        logger.warning("post-run command timed out after %ss: %s", timeout_s, args[0])
        return {"args": args, "exit_code": None, "timed_out": True, "output_tail": ""}
    output = f"{proc.stdout}\n{proc.stderr}".strip()
    return {"args": args, "exit_code": proc.returncode, "timed_out": False, "output_tail": output[-OUTPUT_TAIL_CHARS:]}
