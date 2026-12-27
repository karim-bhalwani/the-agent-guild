"""Validate agent profile configuration and dispatch declarations.

`ci/agent-boundaries.json` lists the tools, subagents, and preloaded skills each
agent may declare, so a boundary change and its proof are one reviewed diff. The
rules in `_invariant_failures` hold whatever that file says.
"""

from __future__ import annotations

import json
import re
import sys
from pathlib import Path

import yaml

REPO_ROOT = Path(__file__).resolve().parents[1]
AGENTS_DIR = REPO_ROOT / "agents"
SKILLS_DIR = REPO_ROOT / "skills"
BOUNDARIES_PATH = Path(__file__).resolve().parent / "agent-boundaries.json"
FRONTMATTER_PATTERN = re.compile(r"^---\s*\n(.*?)\n---\s*(?:\n|$)", re.DOTALL)
BOUNDARY_FIELDS = ("tools", "agents", "skills")

# Tools an agent must never get, even if agent-boundaries.json lists them.
FORBIDDEN_TOOLS = {
    "guardian": {"edit", "execute", "agent"},
    "prompt-builder": {"edit", "execute", "agent"},
    "researcher": {"edit", "execute", "agent"},
    "debug-detective": {"edit"},
    "data-analyst": {"execute"},
}
# Only the senior developer may start a review, and only with the read-only guardian.
GUARDIAN_DELEGATORS = {"senior-developer"}


def _read_frontmatter(path: Path) -> dict[str, object]:
    content = path.read_text(encoding="utf-8")
    match = FRONTMATTER_PATTERN.match(content)
    if match is None:
        raise ValueError(f"{path.name}: missing YAML frontmatter")
    metadata = yaml.safe_load(match.group(1))
    if not isinstance(metadata, dict):
        raise ValueError(f"{path.name}: frontmatter must be a YAML mapping")
    return metadata


def _load_boundaries(path: Path) -> dict[str, dict[str, list[str]]]:
    data = json.loads(path.read_text(encoding="utf-8"))
    agents = data.get("agents") if isinstance(data, dict) else None
    if not isinstance(agents, dict) or not agents:
        raise ValueError(f"{path.name}: 'agents' must be a non-empty object")
    for name, fields in agents.items():
        if not isinstance(fields, dict) or not set(fields) <= set(BOUNDARY_FIELDS) or "tools" not in fields:
            raise ValueError(f"{path.name}: {name}: use only {', '.join(BOUNDARY_FIELDS)}, and always list tools")
    return agents


def _names(value: object) -> list[str]:
    return [item for item in value if isinstance(item, str)] if isinstance(value, list) else []


def _describe(field: str, expected: list[str] | None) -> str:
    if expected is None:
        return "omitted"
    if field == "agents" and expected == ["researcher"]:
        return "researcher only"
    return ", ".join(expected) or "empty"


def _boundary_failures(name: str, profile: dict[str, object], boundary: dict[str, list[str]]) -> list[str]:
    return [
        f"{name}: {field} must be {_describe(field, boundary.get(field))}"
        for field in BOUNDARY_FIELDS
        if profile.get(field) != boundary.get(field)
    ]


def _invariant_failures(name: str, profile: dict[str, object]) -> list[str]:
    failures: list[str] = []
    if "handoffs" in profile:
        failures.append(f"{name}: must not declare handoffs")
    tools = _names(profile.get("tools"))
    if not tools or "*" in tools:
        failures.append(f"{name}: must list its tools, without wildcards")
    failures.extend(f"{name}: must not have {tool}" for tool in sorted(FORBIDDEN_TOOLS.get(name, set()) & set(tools)))
    if "guardian" in _names(profile.get("agents")) and name not in GUARDIAN_DELEGATORS:
        failures.append(f"{name}: must not start guardian")
    return failures


def _skill_failures(name: str, profile: dict[str, object], body: str) -> list[str]:
    """A preloaded skill must exist, be enabled, and keep a by-path fallback for hosts that ignore `skills`."""
    failures: list[str] = []
    for skill in _names(profile.get("skills")):
        skill_path = SKILLS_DIR / skill / "SKILL.md"
        if not skill_path.is_file():
            failures.append(f"{name}: preloaded skill '{skill}' does not exist")
            continue
        metadata = _read_frontmatter(skill_path)
        if metadata.get("disable-model-invocation") is True:
            failures.append(f"{name}: preloaded skill '{skill}' is disabled for the model")
        if f"skills/{skill}/" not in body:
            failures.append(f"{name}: body must also name the path of preloaded skill '{skill}'")
    return failures


def main() -> int:
    failures: list[str] = []
    seen: set[str] = set()
    boundaries = _load_boundaries(BOUNDARIES_PATH)

    for path in sorted(AGENTS_DIR.glob("*.agent.md")):
        try:
            metadata = _read_frontmatter(path)
        except (OSError, ValueError, yaml.YAMLError) as exc:
            failures.append(str(exc))
            continue
        name = metadata.get("name")
        if not isinstance(name, str) or not name:
            failures.append(f"{path.name}: frontmatter name must be a non-empty string")
            continue
        seen.add(name)
        failures.extend(_invariant_failures(name, metadata))
        failures.extend(_skill_failures(name, metadata, path.read_text(encoding="utf-8")))
        if name in boundaries:
            failures.extend(_boundary_failures(name, metadata, boundaries[name]))
        else:
            failures.append(f"{name}: not listed in {BOUNDARIES_PATH.name}")
    failures.extend(f"{name}: listed in {BOUNDARIES_PATH.name} but has no profile" for name in boundaries.keys() - seen)

    if failures:
        for failure in sorted(failures):
            print(f"FAIL: {failure}", file=sys.stderr)
        return 1
    print(f"PASS: agent profile configuration ({len(seen)} agents)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
