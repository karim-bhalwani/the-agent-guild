---
name: systematic-debugging
description: "Evidence-first root-cause analysis before any fix, plus incident mode for live outages. USE FOR: investigating errors, runtime bugs, pipeline failures, and unexpected behavior; triaging production incidents, drafting status updates, and writing blameless postmortems. DO NOT USE FOR: review without a specific error (use guardian), implementing a known fix (use implementer), performance profiling without failures (use guardian), or architecture (use architect)."
argument-hint: "[error message, bug description, or failing behavior]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.3"
  updated: "31-December-2026"
  dependencies: []
---

# Systematic Debugging Skill

> Version: 2.0.3 | Updated: 31-December-2026 | Architect: Karim Bhalwani | Deps: none

## Dependencies

No required skill dependencies. Follow the evidence-grounding rules in `core-guidance` when available. If `core-guidance` is unavailable, require every claim in the report to cite a file path, log line, or command output. If `llm-mem` is unavailable, write the postmortem to the Root Cause Report only and note that persistence was skipped.

---

## Iron Law

> **NO FIXES UNTIL PHASE 3 IS COMPLETE AND THE ROOT CAUSE IS CONFIRMED (reproducible failure + explained trigger-to-symptom chain). Completing Phase 1 alone does not authorize a fix.**
>
> Applying a fix before the root cause is confirmed wastes time, masks the real problem, and introduces new failures. Pressure is not an exception. "It's probably X" is not a root cause. A confirmed root cause is one where: (a) you can reproduce the failure, and (b) you can explain the exact chain of events from trigger to symptom.

## Reference Guides & Templates

- [Rationalizations and Red Flags](references/rationalizations-and-red-flags.md) - Common pitfalls and warning signs during debugging. Load when an obvious fix or repeated approach risks replacing evidence-based investigation.
- [Failure Taxonomy & Strike Counter](references/failure-taxonomy.md) - Failure classification, recovery paths, and the 3-strike escalation rule. Load when a hypothesis fails or escalation is being considered.
- [Domain-Specific Debug Checklists](references/domain-checklists.md) - Load when investigating Spark/PySpark, LLM/RAG, or pipeline orchestration failures.
- [Flaky Tests](references/flaky-tests.md) - Load when a test or command passes and fails on the same code.
- [Component Boundary Instrumentation](references/boundary-instrumentation.md) - Load when a failure crosses multiple components and the exact boundary is unclear; proposes temporary instrumentation only.
- [Root Cause Report Template](templates/root-cause-report.md) - Standard markdown structure for investigation reports. Load when writing an investigation report or Fix Proposal.

<!-- output-template: templates/root-cause-report.md -->

---

## 4-Phase Investigation Methodology

### Phase 1: Root Cause Investigation & Reproducer Loop

**Build a tight feedback loop before any hypothesis.** Construct a red-capable, deterministic, agent-runnable command:

1. **Construct loop**: Failing test, CLI invocation with fixture, curl script, or isolated replay.
2. **Collect baseline evidence**: Read full stack trace, examine recent git diffs, and map execution path.
3. **Minimize the repro**: Strip inputs, steps, and config until every remaining element is required to trigger the failure.
4. **Exit condition**: You can state "The failure occurs in `[component]` when `[exact condition]`" backed by evidence.

If the same test or command sometimes passes and sometimes fails on the same code, load [flaky-tests.md](references/flaky-tests.md). There, a repeated run with a measured failure rate is the reproducer.

Otherwise, if a deterministic reproducer cannot be built after 2 distinct approaches, stop and report what was tried, what evidence exists (logs, traces), and what is missing to reproduce, then ask the user for it. Do not proceed to Phase 3 or propose a fix without a reproducer. Reproducer attempts do not count toward the Phase 3 Strike Counter.

### Phase 2: Pattern Analysis

**Understand whether this is a known pattern with a known fix class:**

1. Find working examples in the codebase.
2. Compare working vs. failing paths to identify the differentiator. If the same code works from a clean start but fails after a restart or on one machine, compare saved state (caches, lock files, local databases, stored settings) before you suspect the code. Keep a copy of that state as evidence before you clear it.
3. Classify the failure type (e.g., null access, off-by-one, type mismatch, race condition, schema drift).

If no working example exists in the codebase (new feature, greenfield repo, or third-party code), record "No working comparator" in the Root Cause Report and substitute documentation, library source, or a minimal known-good snippet as the comparison baseline before proceeding to Phase 3.

### Phase 3: Hypothesis and Testing

**Confirm root cause via isolated experiments:**

1. List up to 3 candidate hypotheses ranked by likelihood, each with the prediction that would confirm or reject it. Then test one at a time, highest-ranked first.
2. Test with the minimal possible diagnostic change (temporary logging, assertions, or boundary instrumentation that is reverted afterward). Do not modify production logic as a hypothesis test; a candidate fix is only applied in Phase 4. Prefix every temporary log line with one unique tag (e.g., `[DEBUG-a4f2]`) so removal is verified with a single search before Phase 4 completes.
3. Document results. Increment the Strike Counter on failed hypotheses (see [Failure Taxonomy](references/failure-taxonomy.md)). At 3 strikes, halt and escalate.

### Phase 4: Implementation & Verification

**Apply minimal fix and verify directly:**

1. Formalize the reproducer into a committed test (must fail before fix, pass after). If no test framework exists, create a minimal standalone reproducer script and commit it as the regression check. If no seam allows testing the failure without heavy mocking, record that as a finding in Open Risks.
2. Apply minimal targeted fix.
3. Verify failing test now passes and full test suite has no regressions. If the full suite cannot be run, run the largest runnable subset, state exactly which tests were skipped and why in the Root Cause Report, and mark the "No regressions" item as partially verified.
4. Search for the same defect elsewhere: the same wrong call, condition, or copied code, not only the same error text. Record the search and each match in the report. Fix a match now only when it is in the requested scope and has the same confirmed cause; give each its own failing test. Report the others and leave them unchanged.
5. Output a Root Cause Report conforming to [Root Cause Report Template](templates/root-cause-report.md). If the template file is not readable, use these sections: Summary (one sentence), Reproducer, Evidence, Root Cause Chain, Fix, Verification, Open Risks. If [Failure Taxonomy & Strike Counter](references/failure-taxonomy.md) is not readable, "escalate" means stop making changes, summarize all three failed hypotheses with evidence, and ask the user whether to invoke the architect skill.

## Workflow Friction

When a skill, tool, or workflow repeatedly causes friction, include a concise
note in the report: expected behavior, observed behavior, evidence, and a
proposed next step. Mark unconfirmed causes as hypotheses. Omit or redact
secrets, personal data, private content, and raw transcripts. Return the note
inline; do not create an issue, publish it, or persist it without authorization.
Convert confirmed problems into non-sensitive synthetic test cases when a
separately authorized change addresses them.

## Incident Mode

Activate when the failure is live in a shared or production environment and users are affected. Incident mode wraps the 4-phase methodology; it does not replace it.

If the environment or user impact is not stated, assume standard mode and begin Phase 1 immediately. In the same reply, include the single question: "Is this failing in a shared or production environment with users affected right now?" Switch to incident mode only if the user later answers yes.

If the user requests only a status update or postmortem for an incident already mitigated or resolved by others, skip Phases 1-4, produce only the requested artifact from the evidence provided, and mark unverified Definition of Done items as `N/A` with a one-line reason.

If the provided evidence does not establish a reproducible failure and a trigger-to-symptom chain, write the Root Cause Chain section as "Unconfirmed", list the leading hypothesis with its supporting evidence, and add an Action Item to run Phases 1-4 before any code fix.

### 1. Triage

Classify severity from observed impact, never from guesses:

| Severity | Observed Impact                                                                                     | Cadence                 |
| -------- | --------------------------------------------------------------------------------------------------- | ----------------------- |
| SEV1     | Full outage, data loss or corruption, or active security exposure                                   | Status every 30 minutes |
| SEV2     | Major feature degraded with no workaround, or >10% of active users or any paying tier affected     | Status every 60 minutes |
| SEV3     | Minor degradation, a workaround exists, or <10% of active users affected with no paying tier impact | Status at milestones    |

If the affected proportion or paying-tier impact cannot be derived from evidence, record `Severity: unconfirmed` and state which signal would confirm it.

### 2. Contain, Then Diagnose

- **Containment is not a fix.** Propose reversible mitigations only: roll back to the last known-good release, disable a feature flag, or shed load. Each proposal names the action, its blast radius, and how to verify it worked.
- **Human executes.** This skill never deploys, rolls back, toggles flags in shared systems, or changes production data. The human (or `release-manager` under human approval) performs containment.
- **Iron Law still applies.** After containment, run Phases 1-4. A code fix waits for a confirmed root cause even when the incident is mitigated.

### 3. Timeline Log

Keep a running log while working. Every entry cites its source (log line, alert, command output, or person):

```markdown
| Time (UTC) | Event                                 | Source            |
| ---------- | ------------------------------------- | ----------------- |
| 14:02      | Error rate alert on checkout API      | Monitoring alert  |
```

### 4. Status Update

Draft updates for a non-technical audience. The human sends them; this skill never publishes.

```markdown
**[SEV{n}] {Service}: {Investigating | Mitigated | Resolved}** ({time} UTC)
- Impact: {who is affected and how, observed only}
- Current action: {what is being done now}
- Next update: {time} UTC
```

### 5. Blameless Postmortem

After resolution, append these sections to the Root Cause Report: **Impact** (duration, users, data), **Timeline** (from the log), **Detection** (how it was found, and how it could be found sooner), **Containment** (what stopped the bleeding), **Root Cause Chain**, **What Went Well**, and **Action Items** (each with an owner role and a verifiable check). Name systems and decisions, never individuals. Offer to persist the postmortem through the `llm-mem` skill so the pattern survives the session.

## Definition of Done

- [ ] Root cause stated in one sentence with evidence citation
- [ ] Failing test exists that reproduces the bug
- [ ] Fix applied passes the failing test
- [ ] No regressions (full test suite passes)
- [ ] Same defect searched for elsewhere, and each match fixed in scope or reported
- [ ] Temporary diagnostics removed (search for the debug tag returns no matches)
- [ ] Original failing scenario re-run manually (not just the test) and observed output included in the report
- [ ] Root Cause Report written
- [ ] Incident mode only: severity recorded from observed impact, timeline log kept with sources, containment proposed (not executed), and blameless postmortem sections appended

## Integration Points

For diagnosis without changes, use `@debug-detective`.

### Read-only Definition of Done

- [ ] Intake and ranked hypotheses are recorded with evidence.
- [ ] Root cause is marked **Confirmed** or **Unconfirmed**.
- [ ] A Fix Proposal includes a Verifier status.
- [ ] A confirmed root cause includes a search for the same defect elsewhere.
- [ ] Stop after the proposal; do not add a regression test or apply the fix.

## Constraints

- **One hypothesis at a time.** Never test multiple simultaneous changes.
- **One fix at a time.** Never apply two fixes in the same commit.
- **Evidence required.** "It seems like" and "probably" are not evidence.
- **3-strike limit.** Three failed hypotheses → architectural escalation, not a fourth attempt.
- **No shared-system actions.** Incident mode drafts and proposes; it never deploys, rolls back, toggles flags, or publishes status updates.
