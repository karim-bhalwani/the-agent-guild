"""Which TAG skill files each run opened, read from the saved tool traces.

    python -m evals.common.skill_files evals/<name>/results/<stamp> [...]

A skill that the host preloads through an agent's `skills` list needs no tool
call, so it does not appear here. A file that appears was opened or run, or the
agent tried to; whether the agent followed it is not visible.
"""

from __future__ import annotations

import json
import re
import sys
from collections.abc import Iterable
from pathlib import Path

_SKILL_FILE_RE = re.compile(r"\bskills[\\/]+([\w-]+(?:[\\/]+[\w.-]+)*[\\/]+[\w.-]*\w\.\w+)")
_SHELL_RE = re.compile(r"powershell|bash|shell|terminal", re.IGNORECASE)
_VIEW_TOOLS = frozenset({"view", "read", "read_file"})

type RunKey = tuple[str, str, int]  # condition, scenario, run


def opened_skill_files(trace: str) -> set[str]:
    """Paths below `skills/` that the run viewed, or named in a shell command."""
    found: set[str] = set()
    for line in trace.splitlines():
        tool, args = _call(line)
        if tool == "skill":
            name = args.get("skill") or args.get("name")
            if isinstance(name, str):
                found.add(f"{name.rsplit(':', 1)[-1]}/SKILL.md")
        elif tool in _VIEW_TOOLS:
            found |= _paths(args, "path", "file_path", "filePath")
        elif _SHELL_RE.search(tool):
            found |= _paths(args, "command", "input")
    return found


def _call(line: str) -> tuple[str, dict[str, object]]:
    try:
        record = json.loads(line)
        args = record.get("toolArgs")
        if isinstance(args, str):
            args = json.loads(args)
    except (json.JSONDecodeError, AttributeError):
        return "", {}
    tool = record.get("toolName")
    return (tool if isinstance(tool, str) else ""), (args if isinstance(args, dict) else {})


def _paths(args: dict[str, object], *keys: str) -> set[str]:
    texts = (value for key in keys if isinstance(value := args.get(key), str))
    return {re.sub(r"[\\/]+", "/", path) for text in texts for path in _SKILL_FILE_RE.findall(text)}


def skill_file_lines(out_dir: Path, runs: Iterable[RunKey]) -> list[str]:
    """A summary table: in how many runs of a scenario each skill file was opened. Empty without traces."""
    opened: dict[tuple[str, str], dict[str, int]] = {}
    totals: dict[tuple[str, str], int] = {}
    conditions: dict[str, None] = {}
    for condition, scenario, run in runs:
        trace = out_dir / "runs" / condition / f"{scenario}-r{run}" / "trace.jsonl"
        if not trace.is_file():
            continue
        conditions[condition] = None
        totals[condition, scenario] = totals.get((condition, scenario), 0) + 1
        for path in opened_skill_files(trace.read_text(encoding="utf-8")):
            counts = opened.setdefault((path, scenario), {})
            counts[condition] = counts.get(condition, 0) + 1
    if not conditions:
        return []
    lines = ["", "## Skill files opened", ""]
    if not opened:
        return [*lines, "No run opened a skill file. A preloaded skill does not show here."]
    lines += [f"| Skill file | Scenario | {' | '.join(conditions)} |", "| --- | --- |" + " --- |" * len(conditions)]
    for (path, scenario), counts in sorted(opened.items()):
        cells = " | ".join(f"{counts.get(c, 0)}/{totals.get((c, scenario), 0)}" for c in conditions)
        lines.append(f"| `{path}` | {scenario} | {cells} |")
    return [*lines, "", "Runs that opened or ran the file. A preloaded skill does not show here."]


def main(argv: list[str] | None = None) -> int:
    folders = [Path(arg) for arg in (sys.argv[1:] if argv is None else argv)]
    if not folders:
        print(__doc__, file=sys.stderr)
        return 2
    for folder in folders:
        runs = sorted(
            (path.parent.parent.name, *_scenario_run(path.parent.name))
            for path in (folder / "runs").glob("*/*/trace.jsonl")
        )
        print(f"# {folder.name}", *skill_file_lines(folder, runs), "", sep="\n")
    return 0


def _scenario_run(name: str) -> tuple[str, int]:
    scenario, _, run = name.rpartition("-r")
    return scenario, int(run)


if __name__ == "__main__":
    raise SystemExit(main())
