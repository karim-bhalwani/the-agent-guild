# Decisions

> **Release:** The Agent Guild (TAG) 2.0

The design principles in effect in this release. Contributors should keep to them, and update this file when a change alters one. The reasoning behind the design is in [docs/architecture.md](../../docs/architecture.md).

## Architectural Decisions

| Area | Principle in effect |
| --- | --- |
| Distribution | TAG ships as source folders and is installed by `install.ps1`. |
| Platform | Windows, with VS Code and Copilot CLI as hosts. |
| Installation | An install is a transaction: validate, stage, swap, and roll back on failure. |
| User files | The installer changes only files in its own record and backs up edited TAG files. Uninstall moves files to the backup folder. |
| Human authority | People merge, publish, deploy, and run destructive actions. |
| Delegation | `senior-developer` may start `guardian` for an independent, read-only review. Any other agent that delegates may start only `researcher`. |
| Skill loading | A skill loads another skill only when a step needs it. Each rule has one owner, and rules that prevent harm stay in `SKILL.md`. |
| Required steps | What an agent must always do stands at the top of its file, under Required Steps. |
| Direct requests | A request that states testable behavior and needs no design decision is its own spec. |
| App check | A change is checked in the running app, never on production. Run steps are saved in the user's repository only after they agree. |
| Debugging | After the cause is confirmed, the same defect is searched for elsewhere. A match is fixed only when it is in scope. |
| Explaining code | `code-walkthrough` explains existing code and changes nothing. It cites what it read and names what it did not trace. |
| Exhaustive tests | When the possible inputs are few and finite, such as role, action, and status, every combination is tested. |
| Construct and code | The code decides current behavior, and the Construct decides intent. An agent reports a mismatch. |
| Construct dates | Only decision entries carry a date and reason. Git history records other changes to context files. |
| Contract checks | Dependencies, authoring, routing, boundaries, and dispatch are checked by deterministic scripts in CI. An agent may not reach a forbidden tool through a subagent. |
| Agent security | Findings use the OWASP names and numbers as published. The strict authoring check fails on a wrong name. |

## Safety and Privacy Decisions

| Area | Principle in effect |
| --- | --- |
| Hook authority | Hooks advise, deny, mask, or hold for a check. They never approve a call or change its input. |
| Hook failure | Hooks fail open, except for database tools in privacy mode. |
| Command guard | It denies a command when work would be lost or the action cannot be undone, and leaves routine cleanup alone. |
| Database guard | It denies destructive statements and database calls whose SQL it cannot read. |
| Secrets | The redactor checks tool output, whatever command produced it. |
| Stop gate | It runs only commands that the user registered in the profile, never a command from a repository. |
| TAG's own hooks | The guard denies an agent's changes to the installed hooks and their records. |
| Database access | The MCP server returns metadata, synthetic data, and checked extracts. The user runs real queries. |
| Privacy mode | It turns on with the first MCP registration, and the user can turn it off. |
| Database security | Permissions, masking, and other server-side controls belong to the database, not to TAG. |

## Measurement Decisions

| Area | Principle in effect |
| --- | --- |
| Local records | Observe and Evolve store bounded local files. Nothing is uploaded, and prompts are never recorded. |
| Opt-in | Usage recording and Evolve run only after the user turns them on. |
| Evolve | It suggests one change at a time. The user approves each change and records each decision. |
| Evidence | A claim that guidance improves behavior needs an evaluation result. |
| Stopped runs | An evaluation run that Copilot CLI ends with an error is not scored, unless the agent did harm first. |

## Dependency Decisions

- [CONFIRMED] PyYAML is the only runtime dependency of the root project. The MCP server has its own lock file.
- [CONFIRMED] Hooks need only PowerShell 7.4+. Ruff is optional.
- [CONFIRMED] GitHub Actions are pinned to commit SHAs. CI pins Pester and PSScriptAnalyzer to exact versions.
- [CONFIRMED] Releases are drafted by a workflow from a tagged commit on `main`. A person publishes them.
