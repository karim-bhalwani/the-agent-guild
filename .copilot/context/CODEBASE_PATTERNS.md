# Codebase Patterns

> **Release:** The Agent Guild (TAG) 2.0

## Coding Style

- [CONFIRMED] Python uses type hints, a line length of 120, and the Ruff rules in `pyproject.toml`.
- [CONFIRMED] PowerShell uses strict mode and terminating errors. The installer supports `-WhatIf` and explicit rollback.
- [CONFIRMED] Skill scripts are standalone. Each one names its packages in a script header and starts with `uv run`.
- [CONFIRMED] Check scripts print readable output and can write the shared `VerificationResult` JSON. Exit code 0 means pass.

## File Formats

| Item | Format | Location |
| --- | --- | --- |
| Agent | Markdown with YAML frontmatter | `agents/<name>.agent.md` |
| Instruction | Markdown with YAML frontmatter and `applyTo` globs | `instructions/<name>.instructions.md` |
| Skill | A folder around `SKILL.md`, with optional `references/`, `scripts/`, `templates/`, `assets/` | `skills/<name>/` |
| Hook registration | Generated JSON at the root of `hooks/` | `hooks/<name>.json` |
| Hook script | PowerShell in a category folder | `hooks/<category>/` |
| Release marker | Key-value text | `.the-agent-guild-version` |

## Hook Patterns

- [CONFIRMED] `ci/generate_hook_registrations.py` writes the registration files. Do not edit them by hand.
- [CONFIRMED] Every hook limits its input, file sizes, run time, and output.
- [CONFIRMED] Messages name a category or a fixed text, never SQL, source excerpts, private paths, or secret values.
- [CONFIRMED] Malformed or unrelated events return `{}`. Database tools in privacy mode are the exception and are denied when the guard cannot run.
- [CONFIRMED] Hooks use native parsers first: the PowerShell AST, `System.Text.Json`, and the Markdown AST.
- [CONFIRMED] Optional registrations ship as `.json.template` files, because VS Code loads every `.json` file under `hooks/`.

## Testing Patterns

- [CONFIRMED] pytest tests are in `tests/test_*.py`. The MCP server has its own environment and tests in `tests/mcp/tag-data-privacy/`.
- [CONFIRMED] Pester tests cover the installer, the hooks, and the hook template. Each suite must be listed in exactly one Windows job in `.github/workflows/audit.yml`.
- [CONFIRMED] Hook tests start real processes, use synthetic data in temporary folders, and never touch the active user profile.
- [CONFIRMED] Guards are tested against labeled examples of what to deny, what to allow, and known gaps.
- [CONFIRMED] Evaluations use synthetic workspaces and score objective evidence such as files, Git state, and traces.

## Configuration Patterns

- [CONFIRMED] Python dependencies are locked in `uv.lock` and `mcp/tag-data-privacy/uv.lock`.
- [CONFIRMED] GitHub Actions are pinned to commit SHAs and use read-only permissions, except in the job that drafts a release.
- [CONFIRMED] The install target is resolved in this order: `INSTALL_TARGET_ROOT`, `COPILOT_HOME`, then `.copilot` in the user profile.
- [CONFIRMED] `.vscode/` is ignored by Git. Editor settings are local.

## Anti-Patterns

- Do not hard-code the profile path in bundled files. Use `<copilot-home>`.
- Do not bypass the installer's checks for overlap, links, shallow roots, or source containment.
- Do not add circular or unresolved skill dependencies.
- Do not weaken, skip, or delete a test to get a passing result.
- Do not treat hook categories as activation filters or permission boundaries.
- Do not create a hook category or registration before it has a real hook.
- Do not commit real data, credentials, or real profile paths. Use synthetic data and `C:\Users\example`.
