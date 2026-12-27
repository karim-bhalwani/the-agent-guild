# Security policy

## Why this matters

TAG installs PowerShell hooks and scripts into your Copilot profile. They run
on your machine with your permissions, so a flaw in the installer, a hook, or
an eval runner can have real impact.

## Supported versions

Only the latest release receives security fixes. Please reproduce against it
before reporting.

## Report a vulnerability

Do not open a public issue for a vulnerability.

1. Open a private vulnerability report on the
   [Security tab](https://github.com/karim-bhalwani/the-agent-guild/security/advisories/new).
2. Include the affected tag, the file or component, steps to reproduce, the
   impact, and a suggested fix if you have one.
3. Do not include real secrets, credentials, or personal data in the report.

We aim to acknowledge reports within 10 working days and to share a fix plan or
assessment within 30 days. This is a small, maintainer-run project, so these are
targets, not guarantees. We credit reporters who want credit.

## In scope

- The installer (`install.ps1`), verification scripts, and release workflow
- Hooks under `hooks/`, including the database-call guard, command guard,
  secret redactor, stop gate, Observe, and Evolve
- Eval runners and any code that executes commands or writes files
- Observe recording anything beyond its nine documented hook-health fields, or
  beyond the seven documented usage fields once the user has turned usage
  recording on
- Observe recording usage without that choice, or naming a component that TAG
  did not ship
- Evolve recording anything while it is off, or anything beyond its six documented
  fields and fixed codes once the user has turned it on
- Secrets or real data committed to the repository

## Out of scope

- Model behavior that varies between runs (prompt-injection robustness is
  measured by the evals, not guaranteed)
- Hooks being fail-open by design when they cannot decide
- Issues in VS Code, GitHub Copilot, or PowerShell themselves; report those to
  their vendors
- Findings that need an already-compromised machine or profile

## Design notes

Hooks fail open, except for database tools in privacy mode, never approve an action, and return
sanitized messages. They are a safety net, not a
security boundary. See [Security and trust](docs/architecture.md#16-security-and-trust-model).
