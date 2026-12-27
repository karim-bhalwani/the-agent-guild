# 5-Minute Orientation

> **Release:** The Agent Guild (TAG) 2.0

## What Is This?

The Agent Guild (TAG) is an MIT-licensed customization pack that turns GitHub Copilot into a disciplined software-delivery team. It adds agents with clear roles, reusable skills, file-pattern instructions, safety hooks, and an optional MCP server that lets Copilot work with a database without seeing its rows. It installs into a Copilot profile on Windows.

## Tech Stack

- [CONFIRMED] PowerShell 7.4+ for the installer and the hooks.
- [CONFIRMED] Python 3.12+ and `uv` for skill scripts, project tooling, and the MCP server.
- [CONFIRMED] Markdown, YAML, and JSON for the customization files.
- [CONFIRMED] GitHub Actions for CI and draft releases.

## How to Run

Run these from the repository root:

```powershell
# Preview an installation; this changes nothing
pwsh -NoProfile -File .\install.ps1 -WhatIf

# Python tests, lint, and types
uv sync --locked
uv run --locked python -m pytest -q
uv run --locked ruff check update_versions.py tests ci evals skills
uv run --locked ty check update_versions.py tests ci evals skills

# Installer, hook, and template tests
Invoke-Pester -Path .\tests, .\templates\hook -Output Detailed
```

Use a disposable profile for development. `CONTRIBUTING.md` shows how to set one up.

## Key Paths

| Path | Purpose |
| --- | --- |
| `README.md` | Installation, first task, and safety overview |
| `docs/architecture.md` | How every part of TAG works |
| `install.ps1` | Installer, uninstaller, and MCP registration |
| `agents/`, `skills/`, `instructions/` | Roles, workflows, and file rules |
| `hooks/` | Hook registrations and scripts by category |
| `mcp/README.md` | Setup and limits of the data privacy MCP server |
| `ci/`, `tests/`, `evals/` | Contract checks, behavior tests, and evaluations |
| `templates/` | Starting points for a new hook, skill, or evaluation |
| `.copilot/context/` | This project context |

## Domain Glossary

- **Agent:** a Copilot role with its own tools and workflow.
- **Skill:** a reusable bundle around a `SKILL.md` file, with optional references, scripts, templates, and assets.
- **Instruction:** rules applied to files that match a pattern.
- **Hook:** a PowerShell script that the Copilot host runs on an event. It can advise, deny, mask a secret, or hold the agent until a check passes.
- **Hook category:** a grouping of hook source and tests. It is not a permission boundary.
- **Privacy mode:** a guard setting that denies direct database access, reads included.
- **Construct:** the six project context files in `.copilot/context/`.
- **Dispatch package:** the work order for a subagent, with its task, workspace, tools, and checks.
- **Verification result:** the shared machine-readable output of the check scripts.

## Current State

- [CONFIRMED] Release 2.0 contains 13 agents, 28 skills, 17 instruction files, the hook categories, and the `tag-data-privacy` MCP server.
- [CONFIRMED] On by default: startup facts, file advisors, command guard, database guard, secret redactor, subagent rules, and local hook-health records.
- [CONFIRMED] Off by default: stop gate, usage recording, Evolve, and the MCP server with its privacy mode.
- [CONFIRMED] Known limits are listed in [ARCHITECTURE.md](ARCHITECTURE.md#known-limits).
