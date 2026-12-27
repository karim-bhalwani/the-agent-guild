## What and why

Closes #

## How I verified it

- [ ] `uv run --locked python -m pytest -q`
- [ ] `Invoke-Pester -Path .\tests, .\templates\hook`
- [ ] Lint: ruff, ty, pymarkdown, yamllint

## Checklist

- [ ] Tests were written first and none were weakened or skipped
- [ ] Docs updated (README and architecture guide) where behavior changed
- [ ] No secrets or real data
- [ ] Hooks fail open, never approve an action, and record no content
