# Agent Lifecycle and Session State Contract

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

## Standard Lifecycle

Every agent task operates through well-defined lifecycle stages with observable proof at boundaries:

1. **Intake & Scope Boundary**: Confirm required inputs and identify whether the task is an assessment (read-only) or an authorized change.
2. **Context Assembly**: Gather relevant files, schemas, and specifications without loading irrelevant context.
3. **Execution**: Perform the analysis or authorized changes following domain-specific constraints.
4. **Verification Gate**: Execute domain proof commands (tests, linters, verifiers) to produce fresh evidence.
5. **Completion & State Update**: Summarize results with cited evidence and update session state when required.

## 3-Strike Escalation Protocol

When an automated fix or implementation step fails:

- First attempt: Diagnose the specific error and apply a targeted correction.
- Second attempt: Re-examine assumptions, verify dependencies, and attempt an alternative fix. Never re-run an identical fix.
- Before the third attempt: run the Strike 2 Premise Gate below.
- Third attempt: If the third attempt fails, **halt execution immediately**.
- Escalate to the user by reporting:
  1. The failing file or command
  2. The exact error message
  3. The three attempted hypotheses/fixes
  4. The shared premise from the Premise Gate and whether evidence confirmed or falsified it
  5. Three concrete choices: provide additional context, approve an alternative approach, or escalate to a different agent.

### Strike 2 Premise Gate (Attack the Premise)

When two fixes fail the same check or gate, suspect the belief they share, not the fixes. Do not write a third fix until this gate is complete:

1. **Write the premise down**: one sentence that both failed fixes assumed to be true, for example "both attempts assumed the payload is UTF-8 decoded before it reaches the validator."
2. **Test the premise directly**: run a read, probe, or rerunnable command whose result would differ if the premise were false. Compare how the failures are distributed, not only their size.
3. **Follow the evidence**: if the premise is falsified, the third attempt must target what the failures have in common that the premise did not predict. If the premise is confirmed, ask the next "why"; the earlier fixes may have treated a consequence instead of the cause.

Record the premise, the probe, and its result in the escalation report if the third attempt also fails.

## Session State Persistence

- Persist session progress to `.copilot/state/SESSION_STATE.md` whenever a task:
  - Spans three or more distinct steps, OR
  - Involves multiple agent delegations.
- Validate session state formatting using `verify_session_state.py` where available.
- Read-only agents (guardian, debug-detective) never write session state; they return state blocks inline for the orchestrator or user to persist. The orchestrator or release-manager persists Guardian's report verbatim.
- Read-only lifecycle exception: read-only diagnostic and review work changes no files. State and reports are returned inline; the orchestrator or user persists them. A read-only agent must not write `SESSION_STATE.md`.

## Visible Acceptance Tests

- The Architect writes acceptance criteria (`AC-*` IDs) in the spec; they are visible to every agent.
- Implementation agents run Red → Green → Blue per `<copilot-home>/skills/tdd-standards/SKILL.md` and hand off a TDD Evidence section.
- Guardian verifies the AC-to-test mapping, checks recorded suite results, and reviews test diffs for gaming. Unobserved checks are marked "not executed by Guardian."

## Human Authority Limits

- Autonomous execution stops at a validated pull request or patch ready for review.
- Merging, deploying, publishing releases, or creating unrequested work is reserved strictly for human maintainers.
