# Guardian Gate Report: {{VERSION_OR_FEATURE}}

## Gate Keeper Report

### Gate Status: {{PASS | PASS WITH NOTES | NEEDS WORK | FAIL}}

{{ONE_LINE_READINESS_JUSTIFICATION}}

### Checks

| Gate | Status | Evidence / Notes |
| ---- | ------ | ---------------- |
| Scope | Pass/Fail/Skipped | {{SCOPE_RESULT}} |
| Code quality | Pass/Fail | {{CODE_RESULT}} |
| Security | Pass/Fail/Skipped | {{SECURITY_RESULT}} |
| TDD evidence | Pass/Fail/Skipped | {{TDD_RESULT}} |
| Performance | Pass/Fail/Skipped | {{PERFORMANCE_RESULT}} |
| No secrets | Pass/Fail | {{SECRETS_RESULT}} |

### Scope Audit

| Requirement / Spec Item | Status | Notes |
| ----------------------- | ------ | ----- |
| {{SCOPE_AUDIT_ROWS}} |

**Scope Verdict:** {{ON TRACK | DRIFT DETECTED | INCOMPLETE}}

### Summary

{{SUMMARY}}

### Findings

| # | Severity | Category | File | Finding | Remediation | Priority |
| - | -------- | -------- | ---- | ------- | ----------- | -------- |
| {{FINDING_ROWS}} |

Every finding uses file:line evidence as `[path:line](path#Lline)` or states explicitly that evidence is unavailable. Suppressed by calibration: {{N_CANDIDATES}}.

**Blocking**

- {{BLOCKING_FINDINGS_OR_NONE}}

**High-Priority Issues (non-blocking)**

- {{HIGH_FINDINGS_WITH_REMEDIATION_WINDOWS}}

**Advisory**

- {{MEDIUM_LOW_INFORMATIONAL_FINDINGS_OR_NONE}}

### Strengths

{{STRENGTHS}}

### Test Coverage Assessment

{{TEST_COVERAGE}}

### TDD Evidence

| AC | Test | Red | Green | Blue |
| --- | --- | --- | --- | --- |
| `AC-*` or `N/A` | {{VISIBLE_TEST}} | {{RECORDED_RED_OR_UNEXECUTED}} | {{RECORDED_GREEN_OR_UNEXECUTED}} | {{RECORDED_BLUE_OR_UNEXECUTED}} |

**Suite evidence:** `{{FULL_AFFECTED_SUITE_COMMAND_OR_NONE}}` -> {{RECORDED_RESULT_OR_NOT_EXECUTED_BY_GUARDIAN}}

**Anti-Gaming Review:** {{ANTI_GAMING_RESULT}}

**Red Spot-Check:** {{RED_CLAIM_AND_DIFF_EVIDENCE}}

### Documentation Staleness

{{DOCUMENTATION_STALENESS}}

### Impact Proof

{{IMPACT_PROOF}}
