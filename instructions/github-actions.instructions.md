---
name: "GitHub Actions Standards"
description: "Secure, reliable GitHub Actions workflows and composite actions. Use when writing or editing files under .github/workflows or .github/actions."
applyTo: ".github/workflows/**/*.yml, .github/workflows/**/*.yaml, .github/actions/**/action.yml, .github/actions/**/action.yaml"
version: "2.0.3"
updated: "29-December-2026"
---

# GitHub Actions Standards

Defaults for any repository. If the org or repo policy differs, follow the policy.

## Security

- Set top-level `permissions: contents: read` and grant extra scopes per job only where needed.
- Pin third-party actions to a full commit SHA with a trailing version comment (`# v4.2.0`).
- Authenticate to Azure and other clouds with OIDC (`id-token: write` plus `azure/login`), not long-lived secrets.
- Never interpolate `${{ github.event.* }}` or other untrusted context into `run:`. Map it to `env:` and reference the quoted variable.
- Avoid `pull_request_target`; if it is required, never check out or execute the PR head code.
- Use `actions/checkout` with `persist-credentials: false` unless a later step pushes.
- Never echo secrets. Mask derived sensitive values with `::add-mask::`.
- Gate production deploys behind environments with required reviewers.

## Reliability

- Set `timeout-minutes` on every job.
- Add `concurrency` groups to PR and deploy workflows, with `cancel-in-progress` for PR runs.
- Declare `shell: pwsh` explicitly for PowerShell steps; for bash steps start with `set -euo pipefail`.
- Use the setup action's built-in dependency cache (`setup-python`, `setup-node`, `astral-sh/setup-uv`).

## Maintenance

- Lint workflows with `actionlint` before committing.
- Enable Dependabot for the `github-actions` ecosystem so pinned SHAs get update PRs.
