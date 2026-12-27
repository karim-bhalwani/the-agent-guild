# Working on The Agent Guild

TAG is a Windows-only customization pack for GitHub Copilot: Markdown agents,
skills, and instructions, PowerShell 7 hooks, an optional Python MCP server, and
evals. Read `CONTRIBUTING.md` and the matching section of `docs/architecture.md`
before you change something.

- Work on a branch and open a pull request. Never push to `main`, merge, tag, or
  publish.
- Write the failing test first. Never weaken, skip, or delete a test.
- Hooks deny, mask, or advise. They never approve, never record prompts, commands,
  or file contents, and fail open. The one exception is a database tool in
  privacy mode, which fails closed.
- Do not edit `hooks/*.json` by hand. Change `ci/generate_hook_registrations.py`
  and run it.
- An agent's tools, subagents, and preloaded skills are listed in
  `ci/agent-boundaries.json`. Change both together.
- Update the README and the architecture guide when behavior, counts, or commands
  change. Record a design decision in
  `.copilot/context/DECISIONS.md`.
- Use synthetic data only. Write profile paths as `C:\Users\example`.
- Do not claim that a guidance change helps without an eval result. List it under
  "Open measurements" in `docs/architecture.md` instead.

Checks, from the repository root:

```powershell
uv run --locked python -m pytest -q
uv run --locked ruff check update_versions.py tests ci evals skills
Invoke-Pester -Path .\tests, .\templates\hook
```
