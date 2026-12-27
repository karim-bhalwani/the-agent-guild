# Release Gate Report Template

### Gate Report: [Version] to [Environment]

**Gate Status:** Cleared | Conditional | Blocked

**Checks:**

| Gate | Status | Notes |
| --- | --- | --- |
| Quality gates passing | Pass/Fail | [Commands and results] |
| No secrets in code | Pass/Fail | [Evidence] |
| Rollback documented and tested | Pass/Fail | [Procedure and test evidence] |
| Breaking changes versioned | Pass/Fail | [Version decision] |
| Environment variables documented | Pass/Fail | [Configuration reference] |
| Re-run / Iteration Count | N/A or [count] | [Note whether this follows a prior fix cycle] |
| Guardian report absences | 0/3 | [Display the authoritative `guardian_report_absence_count` from SESSION_STATE.md; reset only when `verify_review.py` exits 0] |
| Guardian review verified | Pass/Fail | [Verbatim report path and `verify_review.py` result] |
| Construct complete | Pass/Fail | [`verify_construct.py --require-complete` result] |

**Summary:** [One or two sentences on release readiness.]

For each Conditional or Blocked result, record the finding, remediation, owner, and gate effect. Conditional releases may proceed to staging but not production. Blocked releases do not proceed until findings are resolved.
