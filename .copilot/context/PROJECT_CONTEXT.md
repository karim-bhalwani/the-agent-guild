# Project Context

> **Release:** The Agent Guild (TAG) 2.0

`[CONFIRMED]` marks facts that can be checked in this repository. `[DECLARED]` marks the project's stated intent.

## Identity

- [CONFIRMED] The Agent Guild (TAG) is an MIT-licensed customization pack for GitHub Copilot. It contains agents, skills, instructions, hooks, and an optional data privacy MCP server. Sources: `README.md`, `LICENSE`.
- [CONFIRMED] TAG is distributed as source and installed into a Copilot profile with PowerShell. It is not a standalone application or a Python package. Source: `install.ps1`.
- [DECLARED] TAG gives Copilot a process to follow, guards against costly mistakes, and evidence that a person can check. People keep the authority to merge, deploy, and run destructive actions.

## What Is Included

| Component | Count or name | Location |
| --- | --- | --- |
| Agents | 13 | `agents/` |
| Skills | 28 | `skills/` |
| Instructions | 17 | `instructions/` |
| Hooks | Core, data, safety, AI, Observe, and Evolve categories | `hooks/` |
| MCP server | `tag-data-privacy` (optional) | `mcp/` |

## Tech Stack

- [DECLARED] Windows is the only supported operating system. The supported hosts are VS Code with GitHub Copilot, and Copilot CLI.
- [CONFIRMED] PowerShell 7.4+ runs the installer and the hooks.
- [CONFIRMED] Python 3.12+ and `uv` run the skill scripts, the project tooling, and the MCP server. PyYAML is the only runtime dependency of the root project. Source: `pyproject.toml`.
- [CONFIRMED] Development tools are pytest, Ruff, ty, pymarkdown, yamllint, pip-audit, Pester 5.7.1, and PSScriptAnalyzer 1.24.0.
- [CONFIRMED] Agents, skills, and instructions are Markdown with YAML frontmatter. Hook registrations are JSON.

## Entry Points

- [CONFIRMED] Preview an installation: `pwsh -NoProfile -File .\install.ps1 -WhatIf`
- [CONFIRMED] Install: `pwsh -NoProfile -File .\install.ps1`
- [CONFIRMED] Uninstall: `pwsh -NoProfile -File .\install.ps1 -Uninstall`
- [CONFIRMED] Install and register the MCP server: `pwsh -NoProfile -File .\install.ps1 -RegisterMcp`
- [CONFIRMED] Compare an installed profile with the source: `verify-installed-core.ps1`
- [CONFIRMED] Check hook health and build the dashboard: `hooks/the-agent-guild-observe/tag-observe.ps1`
- [CONFIRMED] Manage the optional Evolve records: `hooks/the-agent-guild-evolve/tag-evolve.ps1`
- [CONFIRMED] Register a stop-gate check: `hooks/the-agent-guild-safety/tag-gate.ps1`
- [CONFIRMED] Run an evaluation: `python -m evals.run <name>`
- [CONFIRMED] CI and release workflows: `.github/workflows/audit.yml` and `.github/workflows/release.yml`

## Critical Rules

- [CONFIRMED] The installer changes only TAG's own files, by the record in `tag\install-manifest.json`. Other files stay. A TAG file that the user edited is copied to `tag\backups` before it is replaced. A profile with TAG files but no install record is replaced as a whole once, after a backup.
- [CONFIRMED] The installer rejects unsafe targets, shallow roots, symlinks, junctions, and overlap with the source repository. It rolls back when activation fails.
- [CONFIRMED] `INSTALL_TARGET_ROOT` sets only the install destination. `COPILOT_HOME` sets the destination and where Copilot finds the hooks.
- [CONFIRMED] Hooks never return `allow` or `ask` and never change tool input. They fail open, except for database tools in privacy mode, which fail closed.
- [CONFIRMED] Hook records stay on the user's computer and never contain prompts, commands, or file contents.
- [CONFIRMED] Usage recording and Evolve are off by default. The stop gate does nothing until the user registers a check.
- [DECLARED] Merging, publishing, and deploying are human actions.

## Repository Structure

- [CONFIRMED] `agents/`, `skills/`, `instructions/`, `hooks/`, `mcp/`: the five folders that the installer copies.
- [CONFIRMED] `templates/`: authoring templates for hooks, skills, and evaluations. Not installed.
- [CONFIRMED] `ci/`: deterministic checks of the pack's own contracts.
- [CONFIRMED] `tests/`: pytest and Pester suites with synthetic fixtures.
- [CONFIRMED] `evals/`: evaluations of agent behavior on synthetic projects. They are started by hand, not by CI.
- [CONFIRMED] `docs/`: the architecture guide, measurements, and visual tours.
- [CONFIRMED] `observe/`, `evolve/`: overviews and a sample dashboard. The scripts are in `hooks/`.
- [CONFIRMED] `.copilot/`: TAG's own project context, specification, and session state.
