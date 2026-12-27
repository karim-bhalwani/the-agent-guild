---
spec_schema_version: 1
version: "2.0"
status: "Approved"
date: "2026-12-28"
owner: "Project maintainer"
scope_mode: "HOLD"
---

# The Agent Guild 2.0 specification

This specification describes what TAG 2.0 does. The full design is in [docs/architecture.md](../../docs/architecture.md).

## 1. System Overview

**Goal:** Give GitHub Copilot a process to follow, guards against costly mistakes, and evidence that a person can check.

**In scope:**

- 13 agents, 28 skills, and 17 instruction files.
- Hooks that advise, deny, mask secrets, or hold the agent until a check passes.
- An optional MCP server for database work without real rows.
- Local records of hook health, with optional usage and Evolve records.
- An installer with preview, backup, rollback, and uninstall.

**Out of scope:** macOS and Linux, VS Code Local sessions, the Copilot cloud agent, Copilot code review, database-level security, and automatic merging or deployment.

## 2. Module Boundaries

| Component | Responsibility |
| --- | --- |
| `install.ps1` | Bring TAG's files in a Copilot profile in line with the release |
| `agents/`, `skills/`, `instructions/` | Guide the work |
| `hooks/` | Enforce narrow rules and record hook health |
| `mcp/tag-data-privacy` | Provide metadata, query checks, synthetic data, and checked extracts |
| `ci/`, `tests/`, `evals/` | Check the pack and measure agent behavior |

## 3. Interfaces

| Interface | Contract |
| --- | --- |
| Installer | `install.ps1` with `-WhatIf`, `-Uninstall`, `-RegisterMcp`, `-UnregisterMcp`, and `-BlockMssqlTool` |
| Hooks | One JSON event on standard input and one JSON object on standard output. `{}` means no decision |
| MCP tools | `list_sources`, `list_tables`, `describe_table`, `list_relationships`, `check_query`, `create_synthetic`, `query_synthetic`, `list_extracts`, `read_extract` |
| Observe | `tag-observe.ps1` with `status`, `doctor`, `report`, `dashboard`, `prune`, and switches for collection and usage |
| Check scripts | Readable output, an exit code, and an optional `VerificationResult` JSON file |

## 4. Data Models

| Data | Location in the profile | Content |
| --- | --- | --- |
| Install record | `tag/install-manifest.json` | Hashes of the installed files |
| Backups | `tag/backups/` | The user's version of replaced files |
| Hook health | `tag/observe/` | Hook, outcome, decision category, and duration |
| Evolve records | `tag/evolve/` | Fixed problem codes, the user's decisions, and the project folders that the user named |
| Stop-gate checks | `tag/gates.json` | Commands that the user registered |

Records contain no prompts, SQL, commands, paths, or file contents. The exceptions are entries that the user registers: stop-gate commands and folders, and Evolve project folders.

## 5. Error Handling

| Condition | Behavior |
| --- | --- |
| Unsafe target or altered release files | The installer stops before any change |
| Installation step fails | The installer restores the earlier files and reports any that it could not restore |
| Hook receives malformed or unrelated input | It returns no decision |
| Database guard cannot run in privacy mode | The database tool call is denied |
| Stop-gate check keeps failing | The agent is sent back at most three times in a row, then may stop, and the user sees the failure |
| MCP extract contains personal data that the server recognizes | The whole file is refused |

## 6. Security Considerations

The guards and the redactor catch common mistakes. They are not a security boundary, and a repository can turn all hooks off. Connection strings stay in user environment variables. Users should keep Copilot's own approvals on. See [section 16 of the architecture guide](../../docs/architecture.md#16-security-and-trust-model).

## 7. Performance Requirements

Hooks have a 5-second host timeout, except the stop gate, which has 600 seconds. Measured times are in [docs/measurements.md](../../docs/measurements.md).

## 8. Testing Strategy

pytest covers the Python tools and the MCP server. Pester covers the installer and the hooks with real processes and synthetic data. Contract checks cover the customization files. Evaluations are run by hand because they need Copilot CLI and paid model use.

## 9. Deployment Considerations

A `v*` tag on `main` runs CI, builds the archive and `SHA256SUMS`, and creates a draft release. A person tests and publishes it. Users check the archive, preview the installation, and install.

## 10. Acceptance Criteria

| ID | Given | When | Then | Test Level | Expected Value Source |
| --- | --- | --- | --- | --- | --- |
| AC-001 | A profile with files that are not from TAG | The user installs TAG | Those files stay in place | integration | `docs/architecture.md` section 7.1 |
| AC-002 | A TAG file that the user edited | The user installs TAG again | The edited file is copied to `tag/backups` before it is replaced | integration | `docs/architecture.md` section 7.1 |
| AC-003 | An installation step that fails | The installer handles the failure | The earlier profile files are restored | integration | `docs/architecture.md` section 7.3 |
| AC-004 | An agent that runs `git push --force` | The command guard checks the call | The call is denied with a reason | integration | `docs/architecture.md` section 11.6 |
| AC-005 | A terminal call with a recognized destructive database statement | The database guard checks the call | The call is denied, and the reason names only the category | integration | `docs/architecture.md` section 11.5 |
| AC-006 | Tool output with a secret from a workspace `.env` file | The redactor checks the result | The value is replaced with `[REDACTED-BY-TAG]` | integration | `docs/architecture.md` section 11.6 |
| AC-007 | Privacy mode is on and the database guard cannot run | The agent calls a database tool | The call is denied | integration | `docs/architecture.md` section 11.5 |
| AC-008 | An extract that contains an email address | The agent reads it through the MCP server | The file is refused, and the message does not contain the value | integration | `docs/architecture.md` section 9.5 |
| AC-009 | Agent files and their boundary list | CI runs the boundary check | Tools, subagents, and preloaded skills match the list | unit | `ci/agent-boundaries.json` |
