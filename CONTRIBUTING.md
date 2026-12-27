# Contributing to TAG

Thanks for helping. TAG is a small, opinionated project, so a short
conversation before a large change saves everyone time.

Read the [architecture guide](docs/architecture.md) first. It explains the
principles and invariants that every change must respect.

## Ways to contribute

- **Report a bug** or **request a feature** using the issue templates.
- **Report a vulnerability** privately. See [SECURITY.md](SECURITY.md).
- **Improve docs, skills, agents, hooks, or evals** with a pull request.
- **Fork it and make it your own.** The license allows it. See
  [Working on a fork](docs/architecture.md#183-working-on-a-fork).

For anything larger than a small fix, open an issue first and describe the
problem, not just the solution.

## Set up

You need Windows, PowerShell 7.4+, Python 3.12+, and [uv](https://docs.astral.sh/uv/).
Use a disposable profile, never your real one:

```powershell
$env:COPILOT_HOME = "$env:TEMP\tag-dev-profile"
$env:INSTALL_TARGET_ROOT = $env:COPILOT_HOME
uv sync --locked
pwsh -NoProfile -File .\install.ps1 -WhatIf
```

## Checks to run before a pull request

```powershell
uv run --locked python -m pytest -q
uv run --locked ruff check update_versions.py tests ci evals skills
uv run --locked ty check update_versions.py tests ci evals skills
uv run --locked python ci/verify_guidance_commands.py
uv run --locked python ci/generate_hook_registrations.py --check
uv run --locked python ci/verify_private_paths.py
uv run --locked pymarkdown --config .pymarkdown scan README.md docs/architecture.md SECURITY.md CONTRIBUTING.md
uv run --locked yamllint -c .yamllint .github .yamllint
Invoke-ScriptAnalyzer -Path .\hooks -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
Invoke-Pester -Path .\tests, .\templates\hook -Output Detailed
```

The full list, including the skill and Construct verifiers, is in
[Common commands](docs/architecture.md#182-common-commands). CI runs the same
checks.

## Rules

- **Tests first.** Behavior changes follow Red, Green, Blue. Never weaken, skip,
  or delete a test to make it pass.
- **Keep docs in step.** Update the architecture guide and README when
  behavior, counts, or commands change.
- **Hooks fail open and never approve anything.** The one exception fails
  closed: database tools in privacy mode. Hooks may deny a call, mask a
  secret in a tool result, or, when the user opted in, ask for failing checks to
  be fixed. Do not add hooks that record prompts, file contents, or command text.
- **No secrets and no real data** in code, fixtures, logs, or issues. Use
  synthetic data.
- **Follow the extension guide** in
  [section 17](docs/architecture.md#17-extension-guide) to add an agent,
  skill, instruction, hook, or eval.
- **Change behavior only with evidence.** Prompt or skill changes that claim an
  improvement should pass the
  [optimization gate](docs/architecture.md#14-evaluation).
- Keep changes small and focused. Do not mix refactors with fixes.

## Commits and pull requests

- Use [Conventional Commits](https://www.conventionalcommits.org/): `fix(hooks): ...`,
  `feat(skills): ...`, `docs: ...`. Use the imperative mood and keep the subject
  under 72 characters.
- Fill in the pull request template. Link the issue and say how you verified it.
- Do not push to `main`. Every change goes through a pull request.
- A maintainer reviews every pull request. Merge decisions stay with humans.

## Conduct

Be respectful and assume good faith. Harassment and personal attacks are not
tolerated, and maintainers may remove comments or block users who persist.

## License

By contributing, you agree that your contribution is licensed under the
[MIT License](LICENSE).
