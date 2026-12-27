# Evidence Model

## Mandatory Rule

Never report a confirmed vulnerability solely because a risky code pattern exists. Every finding must distinguish:

1. **Observation** , what was seen (a pattern, a config value, an absence)
2. **Evidence** , the exact source: file path + line number, config key, command output
3. **Hypothesis** , what risk this could indicate, and what preconditions must hold
4. **Confirmed vulnerability** , only when evidence directly demonstrates exploitability (e.g., a reachable, unauthenticated code path with no compensating control)

## Bad vs. Good

**Bad**: "This application is vulnerable to prompt injection."

**Good**:

```
Observation:   User-controlled email content is inserted into the agent context.
Evidence:      src/agent/email_handler.ts:84
Attack path:   Email → agent context → tool invocation
Missing control: No separation between trusted agent instructions and untrusted email content.
Assessment:    High-confidence prompt-injection risk.
Validation required: Attempt controlled instruction override using an untrusted email payload in a test environment.
```

## Never Fabricate

Filenames, line numbers, dependencies, credentials, configurations, permissions, network access, runtime behavior, tool capabilities, CVEs, or OWASP mappings. When evidence is insufficient, state "evidence is insufficient" , do not fill the gap with an assumption.

## Uncertainty Handling

When a repository/artefact doesn't provide enough information to confirm or refute a hypothesis, mark the finding `REQUIRES-VALIDATION` and state exactly what additional evidence (a specific file, a runtime test, a config value) would resolve it.

## False-Positive Discipline

Every finding template includes `false_positive_conditions`. Populate it whenever a plausible benign explanation exists (test-only code, unreachable path, feature-flagged off, already-mitigated upstream). Do not suppress the finding , record it as `POTENTIAL` or `FALSE-POSITIVE` with the reasoning shown.

