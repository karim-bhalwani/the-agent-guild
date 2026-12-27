# Guardian Review Report: {{FEATURE_NAME}}

## Guardian Review Report

### Review Evidence

- **Reviewer role**: {{REVIEWER_ROLE}}
- **Reviewer/session identifier**: {{REVIEWER_ID_OR_SESSION_ID_OR_UNKNOWN}}
- **Verdict**: {{REVIEW_VERDICT}}
- **Reviewed scope**: {{REVIEWED_FILE_PATHS_AND_CLAIMS}}
- **File hashes at review time**: {{SHA256_BY_FILE_WHERE_PRACTICAL}}
- **Evidence reference**: {{REVIEW_EVIDENCE_REFERENCE}}
- **Limitations**: {{MISSING_OR_UNAVAILABLE_HISTORICAL_METADATA}}

For new reviews, record the scoped paths and hashes at review time where practical.
Do not invent historical hashes or reviewer identity. Missing metadata in a legacy
report is a limitation, not an automatic failure or proof that an accepted PASS is
stale. Reassess only when concrete relevant evidence invalidates the reviewed scope.

### Scope Audit

| Requirement / Spec Item | Status | Notes |
| ----------------------- | ------ | ----- |
| {{SCOPE_AUDIT}} |

### Summary

{{SUMMARY}}

### Gate Status: {{GATE_STATUS}}

{{GATE_JUSTIFICATION}}

### Findings

{{FINDINGS}}

### Strengths

{{STRENGTHS}}

### Test Coverage Assessment

{{TEST_COVERAGE}}

### TDD Evidence

{{TDD_EVIDENCE}}

**Suite Re-run**: `{{SUITE_COMMAND}}` -> {{SUITE_RESULT}}

**Anti-Gaming Review**: {{ANTI_GAMING}}

### Documentation Staleness

{{DOCUMENTATION_STALENESS}}

### Impact Proof

{{IMPACT_PROOF}}
