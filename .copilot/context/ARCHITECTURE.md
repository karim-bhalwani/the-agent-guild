# Architecture

> **Release:** The Agent Guild (TAG) 2.0

This is a short map for agents and contributors. The full guide is [docs/architecture.md](../../docs/architecture.md).

## Module Responsibility Map

| Module | Responsibility | Depends On | Used By |
| --- | --- | --- | --- |
| `install.ps1` | Validate, stage, activate, roll back, and uninstall TAG's files; register the MCP server | PowerShell 7.4+; `uv` for MCP registration | Users, tests, evaluations |
| `agents/` | Define roles, tools, allowed subagents, and preloaded skills | Copilot host, skills | Copilot users |
| `skills/` | Provide reusable workflows, references, and helper scripts | Copilot host, Python, `uv` | Agents, users |
| `instructions/` | Provide rules for matching files | Copilot host | Agents |
| `hooks/` | Provide startup facts, advisors, guards, the redactor, the stop gate, Observe, and Evolve | Copilot hook host, PowerShell 7.4+ | Installed profile |
| `mcp/tag-data-privacy` | Give Copilot database metadata, query checks, synthetic data, and checked extracts | Python, `uv`, ODBC driver for SQL Server | Copilot MCP hosts |
| `skills/verification_result.py` | Define the shared result format of the check scripts | Python standard library | Skill and CI checks |
| `ci/` | Check dependencies, authoring, routing, agent boundaries, dispatch, and hook registrations | Python | GitHub Actions |
| `tests/` | Test Python tools, the installer, the hooks, and the MCP server | pytest, Pester | Contributors, CI |
| `evals/` | Measure agent behavior on synthetic projects | Copilot CLI | Maintainers |
| `update_versions.py` | Stamp the version and date | `.the-agent-guild-version` | Maintainers |

## Data Flow

```mermaid
flowchart LR
    Source[TAG source] --> Install[install.ps1]
    Install -->|stage, swap, roll back on failure| Profile[Copilot profile]
    Profile --> Host[Copilot host]
    Host -->|events| Hooks[TAG hooks]
    Hooks -->|advice, deny, or masked result| Host
    Host --> Workspace[User workspace]
    Host -->|tool calls, if registered| MCP[tag-data-privacy]
    MCP -->|metadata only| Database[(User database)]
    Hooks --> Records[Local Observe records]
    Hooks -->|if turned on| Evolve[Local Evolve records]
    Source --> CI[CI checks and tests]
```

## Hook Overview

| Event | Hook | Effect | Default |
| --- | --- | --- | --- |
| `sessionStart` | `session-start.ps1` | Reports whether Git metadata, project context, and a session checkpoint are present | On |
| `postToolUse` | `file-advisors.ps1` | Warns about syntax, companion files, local links, hook registrations, credentials, Python quality, and skill frontmatter | On |
| `preToolUse` | `pre-tool-guards.ps1` | Denies irreversible commands and destructive database calls | On |
| `preToolUse` | `db-call-guard.ps1` | Denies destructive calls through database tools; in privacy mode, denies reads too | On |
| `postToolUse` | `secret-redactor.ps1` | Masks secrets it recognizes before the model sees a result | On |
| `subagentStart` | `subagent-start.ps1` | Gives each subagent a short set of rules | On |
| `errorOccurred` | `host-error.ps1` | Counts errors that Copilot reports | On |
| `agentStop` | `stop-gate.ps1` | Runs the user's own check before the agent finishes | Until a check is registered, does nothing |
| Several | `usage-recorder.ps1` | Records which TAG components are used | Off |
| `postToolUseFailure` | `evolve-recorder.ps1` | Records recurring problems as fixed codes | Off |

## External Integrations

- [CONFIRMED] GitHub Actions runs Python and contract checks on Ubuntu, and installer, hook, and MCP tests on Windows. Dependabot proposes updates for Actions and lock files.
- [CONFIRMED] The Copilot host loads the profile and starts the hooks. TAG does not run a service of its own.
- [CONFIRMED] The MCP server reads metadata from SQL Server, Azure SQL, or SQLite. Connection strings stay in user environment variables.
- [CONFIRMED] The `data-narrative` inspector makes bounded HTTPS `HEAD` requests to public addresses to check that cited links exist. It does not judge whether a claim is true.
- [CONFIRMED] Observe and Evolve write local files only. TAG uploads nothing.

## Known Limits

| Area | Limit |
| --- | --- |
| Guards and redactor | They catch common mistakes. They are not a security boundary. The architecture guide lists what they do not cover. |
| Repository settings | A repository can turn off all hooks with `disableAllHooks` in `.github/copilot/settings.json`. |
| Hosts | VS Code Local sessions, the Copilot cloud agent, and Copilot code review are not covered. |
| Operating systems | The installer and hooks run on Windows only. |
| Offline tests | CI starts real hook processes, but does not prove that a Copilot host delivers events to them. |
| MCP server | It has not been tested against an on-premises SQL Server. |
| Evidence | Evaluations use small synthetic projects. The effect of the safety hooks on agent behavior has not been measured. |
