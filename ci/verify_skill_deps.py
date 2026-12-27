#!/usr/bin/env python3
"""CI enforcement script: verify the skills dependency graph is acyclic.

Parses `metadata.dependencies` from every `skills/*/SKILL.md` frontmatter,
builds a directed graph, and fails if any cycle is found. Also reports any
dependency that references a skill name with no corresponding `SKILL.md`.

Usage:
    python ci/verify_skill_deps.py [--skills-dir skills]

Exit codes:
    0 - graph is acyclic and all dependencies resolve
    1 - cycle detected or unresolved dependency found
    2 - infrastructure error (skills dir missing, no SKILL.md files)
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

# Allow standalone execution from the repository CI directory.
_REPO_ROOT = Path(__file__).resolve().parents[1]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from skills.verification_result import VerificationResult, write_verification_result  # noqa: E402


# Matches the YAML frontmatter block delimited by --- fences.
_FRONTMATTER_RE = re.compile(r"\A---\n(.*?)\n---\n", re.DOTALL)
# Matches `dependencies: [...]` (inline list form) inside frontmatter.
# Allows optional leading whitespace so it matches both top-level and
# nested-under-metadata forms (e.g. `  dependencies: [...]`).
_INLINE_DEPS_RE = re.compile(
    r"^\s*dependencies:\s*\[(.*?)\]\s*$",
    re.MULTILINE,
)
# Matches block-list form:
#   dependencies:
#     - brainstorming
#     - core-guidance
_BLOCK_DEPS_RE = re.compile(
    r"^\s*dependencies:\s*\n((?:\s+-\s+\S+\s*\n)+)",
    re.MULTILINE,
)


def _parse_dependencies(frontmatter: str) -> list[str]:
    """Extract the dependencies list from SKILL.md frontmatter text.

    Supports both inline (`dependencies: ["a", "b"]`) and block-list forms.
    Returns a list of dependency skill names (strings), possibly empty.
    """
    # Inline form first.
    inline = _INLINE_DEPS_RE.search(frontmatter)
    if inline:
        raw = inline.group(1)
        # Split on commas, strip quotes and whitespace, drop empties.
        parts = [p.strip().strip("\"'") for p in raw.split(",")]
        return [p for p in parts if p]

    # Block-list form.
    block = _BLOCK_DEPS_RE.search(frontmatter)
    if block:
        raw = block.group(1)
        parts = [line.strip().lstrip("-").strip().strip("\"'") for line in raw.splitlines()]
        return [p for p in parts if p]

    return []


def _load_skills(skills_dir: Path) -> dict[str, list[str]]:
    """Return {skill_name: [dependency_names]} for every SKILL.md found.

    The skill name is taken from the directory containing SKILL.md (the
    canonical slug), NOT from the `name:` frontmatter field, so that the
    graph keys match the dependency references (which use directory slugs).
    """
    graph: dict[str, list[str]] = {}
    for skill_md in sorted(skills_dir.rglob("SKILL.md")):
        # Use the frontmatter `name` as the canonical skill identity.
        skill_name = skill_md.parent.name
        text = skill_md.read_text(encoding="utf-8")
        fm_match = _FRONTMATTER_RE.match(text)
        if fm_match:
            name_match = re.search(r"^\s*name:\s*(.+)$", fm_match.group(1), re.MULTILINE)
            if name_match:
                skill_name = name_match.group(1).strip().strip("\"'")
        deps: list[str] = []
        if fm_match:
            deps = _parse_dependencies(fm_match.group(1))
        graph[skill_name] = deps
    return graph


def _detect_cycles(graph: dict[str, list[str]]) -> list[list[str]]:
    """Return a list of cycles (each a list of node names) in the graph.

    Uses iterative DFS with a recursion stack to detect back edges. Each
    cycle is reported once, starting from the smallest-indexed node in it.
    """
    cycles: list[list[str]] = []
    # 0 = unvisited, 1 = on stack, 2 = done
    state: dict[str, int] = {node: 0 for node in graph}

    def _dfs(start: str) -> None:
        # Iterative DFS to avoid Python recursion limits on large graphs.
        stack: list[tuple[str, int]] = [(start, 0)]
        state[start] = 1
        path: list[str] = [start]
        while stack:
            node, idx = stack[-1]
            neighbors = graph.get(node, [])
            if idx < len(neighbors):
                stack[-1] = (node, idx + 1)
                nxt = neighbors[idx]
                if state.get(nxt, 0) == 0:
                    state[nxt] = 1
                    path.append(nxt)
                    stack.append((nxt, 0))
                elif state.get(nxt, 0) == 1:
                    # Back edge: found a cycle. Reconstruct from nxt to node.
                    cycle_start = path.index(nxt)
                    cycle = path[cycle_start:] + [nxt]
                    cycles.append(cycle)
                # state == 2: already fully processed, skip.
            else:
                state[node] = 2
                path.pop()
                stack.pop()

    for node in sorted(graph):
        if state[node] == 0:
            _dfs(node)

    return cycles


def _find_unresolved(graph: dict[str, list[str]]) -> dict[str, list[str]]:
    """Return {skill_name: [unresolved_deps]} for deps with no SKILL.md."""
    known = set(graph.keys())
    unresolved: dict[str, list[str]] = {}
    for skill, deps in graph.items():
        missing = [d for d in deps if d not in known]
        if missing:
            unresolved[skill] = missing
    return unresolved


def _write_result(path: Path | None, result: VerificationResult) -> bool:
    """Write an optional result and report whether publication succeeded."""
    if path is None:
        return True
    try:
        write_verification_result(path, result)
    except OSError as exc:
        print(f"ERROR: cannot write verification result to {path}: {exc}", file=sys.stderr)
        return False
    return True


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Verify the skills dependency graph is acyclic.",
    )
    parser.add_argument(
        "--skills-dir",
        type=Path,
        default=Path("skills"),
        help="Path to the skills directory (default: skills)",
    )
    parser.add_argument("--json-output", type=Path, help="Write the canonical verification result JSON.")
    args = parser.parse_args()

    skills_dir: Path = args.skills_dir
    if not skills_dir.is_dir():
        print(
            f"ERROR: skills directory not found: {skills_dir}",
            file=sys.stderr,
        )
        result = VerificationResult(
            check="skill_dependencies",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=[f"skills directory not found: {skills_dir}"],
            finding_codes=["SKILL_DEPENDENCY_INPUT_ERROR"],
        )
        _write_result(args.json_output, result)
        return 2

    try:
        graph = _load_skills(skills_dir)
    except (OSError, UnicodeError) as exc:
        print(f"ERROR: cannot read skill metadata: {exc}", file=sys.stderr)
        result = VerificationResult(
            check="skill_dependencies",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=[f"cannot read skill metadata: {exc}"],
            finding_codes=["SKILL_DEPENDENCY_INPUT_ERROR"],
        )
        _write_result(args.json_output, result)
        return 2
    if not graph:
        print(
            f"ERROR: no SKILL.md files found under {skills_dir}",
            file=sys.stderr,
        )
        result = VerificationResult(
            check="skill_dependencies",
            status="error",
            executed=False,
            discovered=0,
            passed=0,
            failed=0,
            exit_code=2,
            evidence=[f"no SKILL.md files found under {skills_dir}"],
            finding_codes=["SKILL_DEPENDENCY_INPUT_ERROR"],
        )
        _write_result(args.json_output, result)
        return 2

    print(f"Loaded {len(graph)} skills from {skills_dir}")

    # Check for unresolved dependencies first (these are often the root
    # cause of apparent cycles or silent skips).
    unresolved = _find_unresolved(graph)
    errors: list[str] = []
    for skill, missing in sorted(unresolved.items()):
        for dep in missing:
            errors.append(
                f"unresolved dependency: skill '{skill}' depends on '{dep}' but no skills/{dep}/SKILL.md exists"
            )

    # Check for cycles.
    cycles = _detect_cycles(graph)
    for cycle in cycles:
        path_str = " -> ".join(cycle)
        errors.append(f"cycle detected: {path_str}")

    edge_count = sum(len(deps) for deps in graph.values())
    discovered = len(graph) + edge_count + len(cycles)

    if errors:
        print(f"\nFAIL: {len(errors)} error(s) found:")
        for e in errors:
            print(f"  - {e}")
        result = VerificationResult(
            check="skill_dependencies",
            status="fail",
            executed=True,
            discovered=discovered,
            passed=discovered - len(errors),
            failed=len(errors),
            exit_code=1,
            evidence=errors,
            finding_codes=["SKILL_DEPENDENCY_INVALID"],
        )
        if not _write_result(args.json_output, result):
            return 2
        return 1

    # Summary of the graph for visibility.
    print(f"Graph: {len(graph)} nodes, {edge_count} edges, 0 cycles, 0 unresolved")
    print("PASS: skills dependency graph is acyclic and all dependencies resolve")
    result = VerificationResult(
        check="skill_dependencies",
        status="pass",
        executed=True,
        discovered=discovered,
        passed=discovered,
        failed=0,
        exit_code=0,
        evidence=[f"Validated {len(graph)} skills and {edge_count} dependency edges"],
        finding_codes=[],
    )
    if not _write_result(args.json_output, result):
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
