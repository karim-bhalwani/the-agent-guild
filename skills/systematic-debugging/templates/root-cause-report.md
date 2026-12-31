# Root Cause Report Template

```markdown
## Root Cause Report

**Date**: YYYY-MM-DD
**Reporter**: [agent or person]
**Severity**: Critical / High / Medium / Low

### Symptom

[Exact observed behavior, including error message and stack trace]

### Root Cause

**Status:** Confirmed | Unconfirmed

Confirmed form:

- [One-sentence statement of the reproduced root cause]
- [Which component, condition, and exact code path form the trigger-to-symptom chain]

Unconfirmed form:

- [State that root cause is not established]
- [Name the leading hypothesis and the evidence still required to confirm or reject it]

### Evidence Chain

1. [Observation 1] -> [leads to]
2. [Observation 2] -> [leads to]
3. [Confirmed root cause]

### Hypotheses Considered

Per-hypothesis trail:

#### Hypothesis [N]: [Description]

- **Confidence:** [High / Medium / Low]
- **Prediction:** [What result would confirm or reject this hypothesis]
- **Test:** [Exact repro, read, or isolated diagnostic]
- **Evidence:** [Observed file, line, log, or command evidence]
- **Conclusion:** Confirmed | Rejected | Inconclusive
- **Reason:** [Why the evidence confirms, rejects, or cannot decide]

### Fix Proposal

- **Fix description:** [Smallest change that addresses the confirmed root cause]
- **Rationale:** [How trigger-to-symptom chain is broken]
- **Related functionality and regression risks:** [What may change and what runtime checks are required]
- **Same defect elsewhere:** [Search used, and each match with file and line, or `None found`]
- **Temporary instrumentation:** [List needed locations and redirect target]
- **Cleanup Required:** [Every temporary instrumentation file or path, or `None`]
- **Verifier Status:** Proposal Verified | Needs Runtime Testing | Fix Incomplete

The Fix Proposal variant must not claim that runtime regressions pass. Runtime testing belongs to the implementing agent.

### Fix Applied (Post-Implementation Only)

[Description of the minimal change made]
[File(s) modified]

For read-only diagnosis, omit this section. Only the implementing agent fills it after applying the fix.

### Verification (Post-Implementation Only)

- [ ] Failing test written and now passes
- [ ] Full test suite passes
- [ ] Direct test and linter evidence verified

Read-only diagnosis reports omit these checkboxes and must not claim runtime verification.
```
