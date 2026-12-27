# Web Application / API / Cloud Security Reference

**Source**: OWASP Top 10:2025 (official, supersedes 2021). See `taxonomy.md` for version/status. For deep per-finding code review beyond this quick reference, defer to the `guardian` skill, which owns general OWASP Top 10 web code review.

Load this file when the target is a traditional web application, API, cloud application, or microservice with no significant AI/agent component.

## Quick Reference (verify exact 2025 category names/order against the official source before citing in a report; do not assume the 2021 ordering still applies)

Typical carried-forward risk families to check for evidence of, mapping to whichever official 2025 category applies once confirmed:

- Broken access control
- Cryptographic failures
- Injection (SQL, command, template, NoSQL)
- Insecure design
- Security misconfiguration
- Vulnerable and outdated components
- Identification and authentication failures
- Software and data integrity failures
- Security logging and monitoring failures
- Server-side request forgery (SSRF)

## Evidence to Collect

- Authorization checks at the tool/API boundary, not just in the UI (see `checks/authorization.md`)
- Parameterized queries / ORM usage vs. string concatenation (see `checks/injection.md`)
- Secrets in code/config/logs (see `checks/secrets.md`)
- Dependency manifest + lockfile presence, known-CVE scan results (see `checks/dependencies.md`)
- TLS/crypto configuration, password hashing algorithm choice
- Logging of security-relevant events (auth failures, privilege changes)

## Relationship to Guardian

`guardian` performs baseline OWASP web code review as part of general quality review. Use this skill instead of, or in addition to, `guardian` when the request is specifically a security _assessment_ (with evidence-first findings, attack-chain analysis, and a formal report) rather than a general code review pass.
