---
name: ops
description: "CI/CD, GitHub Actions, Docker, deployment automation, IaC, and release patterns. USE FOR: building pipelines and workflows, container configs, deployments, and release automation. DO NOT USE FOR: business logic (use implementer), system topology (use architect), release gate decisions (use @release-manager), security audits (use @guardian), or Airflow DAGs (use @data-engineer)."
argument-hint: "[CI/CD or deployment task]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.3"
  updated: "29-December-2026"
  dependencies: []
---

# Ops Skill - CI/CD, Deployment & Automation

> Version: 2.0.3 | Updated: 29-December-2026 | Architect: Karim Bhalwani | Tiered: core (~140 lines) + on-demand references

Unified reference for operational automation. For copy-ready templates (GitHub Actions, Docker, Terraform, release checklists), load the deep-dive reference.

## Core Principles

- **Immutable artifacts**: every build produces a versioned, unchangeable artifact
- **Environment parity**: dev/staging/prod from same templates
- **Secrets in vaults**: never in code, config, or CI logs
- **Rollback before deploy**: document rollback plan BEFORE deployment
- **Promote, do not rebuild**: promote the tested artifact through environments; change configuration only, never rebuild for production.

## Mechanical Enforcement

> When a behavioral rule fails twice in retrospectives, promote it to a mechanical check. Linters and CI are more reliable than prompt instructions.
>
> Look for repeats in `.copilot/artifacts/reviews/`: the same finding in two reports of different changes counts as two failures. Findings repeated only between rounds of one review do not count.

### Promote-to-Code Decision Rule

1. **Trigger**: behavioral rule caused rework 2+ times
2. **Action**: write a mechanical check (pre-commit hook, lint rule, or CI job)
3. **Prove**: run the check on the original mistake (the old commit, or a scratch copy with the mistake put back) and see it fail for that reason. Then run it on the current code and see it pass. A check that has never failed may be checking nothing. If the mistake cannot be reproduced, say that the check is unproven.
4. **Record**: log in `.copilot/context/DECISIONS.md` as an ADR
5. **Remove redundancy**: only after the proof, move the original prompt instruction verbatim into `.copilot/context/DECISIONS.md` under the relevant ADR entry, then delete it from the prompt.

### Enforcement Layers

| Layer                | Catches                                               | Speed   | Scope      |
| -------------------- | ----------------------------------------------------- | ------- | ---------- |
| **Pre-commit hooks** | Style, structure, obvious violations                  | Seconds | Per-commit |
| **CI workflow**      | Cross-file issues, Construct freshness, doc staleness | Minutes | Per-PR     |
| **Guardian review**  | Design quality, logic correctness, architectural fit  | Minutes | Per-PR     |

Load [mechanical-enforcement.md](./references/mechanical-enforcement.md) for copy-ready pre-commit, ruff, and CI config templates.

## Quick Reference: Key Patterns

### GitHub Actions

- Standard CI: lint > test > security scan (parallel where possible)
- Reusable workflows via `workflow_call` for DRY deployment
- Matrix strategy for cross-version/cross-OS testing
- Cache pip/npm dependencies with `uses: actions/cache@0057852bfaa89a56745cba8c7296529d2fc39830  # v4.3.0`

### Docker

- Multi-stage builds, pin base image versions, non-root user
- `.dockerignore` for build context optimization
- Health checks for orchestrated deployments

### Deployment

- Azure: OIDC via `uses: azure/login@514eba5804f0f7e4d1ff10eb33856fe14bc5f3f2  # v2.3.2`, deployment slots for zero-downtime
- Azure Container Apps and AKS: load [azure-containers.md](./references/azure-containers.md) for hosting choice, identity, private networking, probes, and rollout in a zero trust environment
- Databricks: ops owns the CI/CD wiring (GitHub Actions job that runs `databricks bundle deploy`); data-engineering owns the Asset Bundle contents (job/DAG definitions). Hand off pipeline logic to data-engineering.
- Blue-green or canary for stateless services
- Test the documented rollback before production deployment.
- Database schema migrations: apply forward-only changes ensuring backward compatibility with running services. To rename or replace a column in use, follow the steps in [SQL standards](../../instructions/sql-standards.instructions.md)
- For deployments that include schema migrations, the rollback plan must specify: (1) redeploy previous application version (compatible because migrations are backward compatible), and (2) a forward-fix migration to undo data effects if needed - never a down-migration.

### Release Management

- Semantic versioning: `MAJOR.MINOR.PATCH`
- Changelog in Keep a Changelog format
- Promote the same tested artifact through staging and production; allow configuration-only differences.
- Release checklist: CI green, changelog updated, version bumped, security scan clean, staging tested, rollback documented, tag pushed

### Secret Rotation

- Document secret rotation and automate it where possible.
- In GitHub Actions, reference credentials through `${{ secrets.X }}`. Use vault references or environment variables elsewhere; never inline credentials in workflows, scripts, or defaults.

### Infrastructure as Code

- Terraform: modules for reuse, remote state backend, environment variables
- Idempotent: running twice produces same result

For full templates and examples of all patterns above, load [cicd-patterns-deep-dive.md](./references/cicd-patterns-deep-dive.md).

## Definition of Done

- [ ] CI pipeline runs green (lint, test, security scan)
- [ ] Docker image builds and runs with health check passing
- [ ] Rollback plan documented before deployment
- [ ] Rollback tested before production deployment
- [ ] The same tested artifact is promoted to production without rebuilding
- [ ] Secrets managed via vault/env vars (none in code)
- [ ] Secret rotation documented and automated where possible
- [ ] Release checklist completed
- [ ] Mechanical enforcement (pre-commit hook, lint rule, or CI job) in place for each Core Principle: immutable artifacts, environment parity, no secrets in code/config/logs, rollback plan documented.

## Constraints

- Does NOT write application business logic (pipelines and automation only)
- Does NOT manage secrets directly (provides vault integration patterns)
- Does NOT perform security audits (consult guardian)
- Does NOT design system architecture (consult architect)

## Common Pitfalls

- Over-complex pipelines: start simple, add stages only when justified
- Missing rollback plan: every deployment needs one
- Secret leakage: never echo secrets in logs
- Flaky tests in CI: find the cause with `systematic-debugging`. Quarantine only if the user agrees, with an owner and a date
- Manual steps in "automated" pipelines: if it requires human intervention, it's not automated

## References

Load on demand for specific sub-tasks. If a referenced file is not available, generate a minimal inline template based on the Quick Reference patterns above and note that the full template should be added to the references directory.

- [cicd-patterns-deep-dive.md](./references/cicd-patterns-deep-dive.md) - Full GitHub Actions templates (CI, reusable workflows, matrix, caching, PR automation), Docker patterns, deployment configs (Databricks, Azure), release management (semver, changelog, checklist), IaC (Terraform). **Load when building or modifying pipelines.**
- [azure-containers.md](./references/azure-containers.md) - Azure Container Apps and AKS in a zero trust environment. **Load when deploying a containerized app to Azure.**
- [mechanical-enforcement.md](./references/mechanical-enforcement.md) - Pre-commit hooks, ruff rules, GitHub Actions enforcement workflows. **Load when promoting a behavioral rule to a mechanical check.**
- [release-pipeline-template.md](./references/release-pipeline-template.md) - Copy-ready GitHub Actions release pipeline with optional pytest/coverage and Databricks OIDC notes. **Load when creating or updating a release pipeline.**
- [release-gate-report.md](./references/release-gate-report.md) - Release Gate Report with Guardian and Construct verification rows. **Load when preparing a release gate decision.**

### Scripts

- [check_pipeline_health.py](./scripts/check_pipeline_health.py) - CI/CD config validator (hard-coded secrets, unpinned images, deprecated runners, missing timeouts).
- [lint_agent_legible_errors.py](./scripts/lint_agent_legible_errors.py) - Linter enforcing agent-legible error messages with remediation hints.
