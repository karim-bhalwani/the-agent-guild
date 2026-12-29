# Web Application / API / Cloud Security Reference

**Source**: OWASP Top 10:2025 (official, supersedes 2021). See `taxonomy.md` for version/status. For deep per-finding code review beyond this quick reference, defer to the `guardian` skill, which owns general OWASP Top 10 web code review.

Load this file when the target is a traditional web application, API, cloud application, or microservice with no significant AI/agent component.

## Quick Reference (OWASP Top 10:2025)

- A01 Broken Access Control (now includes server-side request forgery, SSRF)
- A02 Security Misconfiguration (includes XML external entities, XXE)
- A03 Software Supply Chain Failures (widens the 2021 category for vulnerable components to dependencies, build, and distribution)
- A04 Cryptographic Failures
- A05 Injection (SQL, command, template, NoSQL)
- A06 Insecure Design
- A07 Authentication Failures
- A08 Software or Data Integrity Failures
- A09 Security Logging & Alerting Failures
- A10 Mishandling of Exceptional Conditions (new: improper error handling, failing open)

The numbers changed from 2021. Never carry a 2021 number into a report.

## Evidence to Collect

- Authorization checks at the tool/API boundary, not just in the UI (see `checks/authorization.md`)
- Parameterized queries / ORM usage vs. string concatenation (see `checks/injection.md`)
- Secrets in code/config/logs (see `checks/secrets.md`)
- Dependency manifest + lockfile presence, known-CVE scan results (see `checks/dependencies.md`)
- TLS/crypto configuration, password hashing algorithm choice
- Logging of security-relevant events (auth failures, privilege changes)

## Relationship to Guardian

`guardian` performs baseline OWASP web code review as part of general quality review. Use this skill instead of, or in addition to, `guardian` when the request is specifically a security _assessment_ (with evidence-first findings, attack-chain analysis, and a formal report) rather than a general code review pass.
