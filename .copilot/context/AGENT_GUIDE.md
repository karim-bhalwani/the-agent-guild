# Agent Guide

> **Release:** The Agent Guild (TAG) 2.0

Rules for AI agents that work on this repository. People should start with `CONTRIBUTING.md`.

## Do-Not-Touch Zones

- Do not edit `.venv/`, `.pytest_cache/`, or `.ruff_cache/`.
- Do not install TAG, or change files, in the user's real Copilot profile without explicit approval. Use a disposable profile.
- Do not bypass the installer's target, link, and overlap checks.
- Do not edit `hooks/*.json` by hand. Change `ci/generate_hook_registrations.py` and run it.
- Do not change workflow permissions or pinned Action SHAs unless the task asks for it.
- Do not push to `main`, merge, tag, or publish.

## Safe Extension Points

| To add | Where | Also update |
| --- | --- | --- |
| Agent | `agents/<name>.agent.md` | `ci/agent-boundaries.json`, `skills/task-routing/SKILL.md`, `ci/skill-routing-cases.json` |
| Skill | `skills/<name>/SKILL.md`, from `templates/skill/` | `tests/fixtures/skill-scenarios.json` |
| Instruction | `instructions/<name>.instructions.md` | None, if its globs do not overlap with another file |
| Hook | `hooks/<category>/`, from `templates/hook/` | `ci/generate_hook_registrations.py`, `tests/hooks/<category>/` |
| Evaluation | `evals/<name>/`, from `templates/eval/` | A scoring test in `tests/` |
| Contract check | `ci/` | `.github/workflows/audit.yml` |

Update `README.md` and `docs/architecture.md` when behavior, counts, or commands change. The full recipes are in [section 17 of the architecture guide](../../docs/architecture.md#17-extension-guide).

## Agent-Specific Instructions

### senior-developer

- Write the failing test first, then run the focused pytest, Ruff, ty, or Pester checks.
- Keep the installer's safety checks, rollback, and handling of files that are not from TAG.

### ai-engineer

- The AI work here is agent, skill, instruction, and evaluation content.
- Keep the routing, dependency, and agent boundary checks passing.
- Do not claim that a guidance change helps without an evaluation result.

### data-engineer

- The repository has no production data pipeline. Data code is limited to the MCP server and to skill scripts.
- The MCP server must never return real database rows through its metadata tools.

### guardian

- Review installer replacement and rollback, target checks, and link handling with extra care.
- Treat offline hook tests and live Copilot behavior as separate evidence.
- `gate-report.md` holds the Gate Keeper result, and `review-report.md` is the file that `verify_review.py` checks. Do not swap them.
