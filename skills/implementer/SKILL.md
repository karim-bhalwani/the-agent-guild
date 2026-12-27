---
name: implementer
description: "Write features, fix bugs, refactor, and add tests against an approved design, SPEC.md, or plan; step 4 of brainstorming → architect → concise-planning → implementer. USE FOR: writing the code a spec already defines, producing working, tested code, and behavior-preserving refactors. DO NOT USE FOR: deciding what to build (use brainstorming), architecture (use architect), the checklist (use concise-planning), review (use guardian), or unknown errors (use systematic-debugging)."
argument-hint: "[feature or code to implement]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.1"
  updated: "28-December-2026"
  dependencies: ["architect", "guardian", "tdd-standards"]
---

# Implementer Skill - High-Integrity Development

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

> Version: 2.0.1 | Updated: 28-December-2026 | Architect: Karim Bhalwani

> **Pipeline position**: **build** (4 of 4) - `brainstorming` -> `architect` -> `concise-planning` -> **`implementer`** for feature and architectural work. Localized fixes and behavior-preserving refactoring use the Execution Contract below, not a line-count shortcut.

## Dependencies

Load the relevant dependency via `read_file` when the selected execution path requires it.

- `<copilot-home>/skills/architect/SKILL.md` - required for work governed by a formal specification or an architectural escalation, not an eligible mini-contract fix or refactor.
- ★ `<copilot-home>/skills/tdd-standards/SKILL.md` - the Red/Green/Blue standard: acceptance-criteria tracing, native runners, anti-gaming rules, and the TDD Evidence handoff template. Load before any behavior change.
- `<copilot-home>/skills/guardian/SKILL.md` - required for independent review requested by the user or mandated by sensitive-change policy. Its review requirements are not waived by this contract.

## Overview

The Implementer skill turns architectural specifications into working, tested, and high-performance software. It emphasizes readability, consistency, and a "Type-Safety First" approach.

## Core Principles

1. **Readability First**: Optimize code for the reader, not the writer.
2. **Consistency**: Adhere strictly to existing project patterns and coding standards.
3. **Simplicity**: Straightforward solutions over clever ones. Refactor complexity into focused functions.
4. **Fail Fast & Explicitly**: Validate boundaries and use custom exceptions.
5. **Test-Driven Reliability**: Write tests before implementation for features. For eligible fixes and refactoring, select executable verification through the Execution Contract; prefer a practical failing regression test for a fix.
6. **Type Safety**: Use complete type annotations (Python 3.11+) for documentation and bug prevention.
7. **Deterministic Tests**: Control time, randomness, and external boundaries so tests produce repeatable results.
8. **Small, Reviewable Changes**: Keep each change focused and its diff easy to review.

## Coding Standards (Python)

- **Imports**: Grouped by Standard Library, Third-Party, and Local with blank lines between groups (add a Future group only when a `__future__` import is explicitly required).
- **Naming**: `UPPER_CASE` for constants, `CapWords` for classes, `snake_case` for functions/variables.
- **Paths**: Use `pathlib.Path` exclusively.
- **Strings**: Use f-strings for formatting (except logging).
- **Docstrings**: Google Style required for all public APIs.
- **Exceptions**: Define custom hierarchies with meaningful messages (e.g., `ApplicationError` -> `ValidationError`).

## Execution Contract

This section owns small-fix eligibility, verification, and behavior-preserving refactoring.
Consumers reference it rather than maintain competing spec, TDD, or line-count rules.
Protected policy and higher-priority instructions remain authoritative.

### Risk-Based Eligibility

Inspect the affected code and intended result before editing. State the selected path and
reason in a brief preflight. Developers do not need to choose an internal workflow command.

| Path                         | Eligibility                                                                                                                                                     | Required execution                                        |
| ---------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------- |
| Small fix                    | Understood defect with localized effects; no architectural, public API, dependency, data-schema, or module-boundary change; no sensitive or protected path      | Mini-contract and focused executable verification         |
| Behavior-preserving refactor | Bounded effects and an explicit behavioral invariant; no contract, ownership, module-boundary, sensitive, or protected change requiring formal design or review | Mini-contract, baseline, and same-input equivalence proof |
| Escalation required          | Security or authorization sensitivity, data-loss risk, protected authority, architectural impact, required formal approval, or unresolved risk                  | Existing design, approval, review, and policy gates       |

Line count is a review signal, never sufficient permission to bypass a gate. Multiple files
alone do not determine risk. Reclassify before further edits when scope grows or uncertainty
appears. Unknown risk is not low risk; module-boundary changes retain formal spec requirements.

### Mini-Contract

For an eligible fix or refactor, state two to four bullets before editing:

- **Inputs/Outputs**: what data goes in, what comes out
- **Data shapes**: key types, schemas, or models involved
- **Error modes**: what can fail, how it should fail
- **Success criteria**: how to verify it works

This replaces the formal spec requirement for eligible work. Do not require task
decomposition, delegation, or a review handoff solely because it is implementation work.
Honor explicit review requests and existing sensitive-change review requirements.

### Verification And Refactoring

For a fix, prefer the smallest practical regression test: run it before editing, confirm
the intended failure for the expected reason, then rerun after the fix. If the check passes
or fails outside the expected assertion, investigate before editing. If that test path is
unavailable or disproportionate, explain why and select the closest executable check before editing.
CLI fixtures, isolated replays, and existing behavior checks can provide that proof;
source inspection alone cannot. Never fabricate failing-before evidence.

For a refactor, define the observable invariant and capture a representative baseline
through the public interface before editing. Reuse existing tests when they encode that
invariant. Replay the same inputs, fixtures, and environment after each meaningful change
and compare outputs, exit codes, persisted effects, or hook decisions. Normalize only
named nondeterministic fields justified before the baseline comparison. No baseline means
no equivalence claim. Before claiming equivalence, demonstrate that the check can detect a
behavior change: in a disposable scratch copy outside the working tree, make one deliberate
change to behavior covered by the check and confirm the same check fails. Never inject the
canary into the working tree. If no safe, representative canary is possible, report the
equivalence as unproven. Keep defect corrections separate unless a scope change is approved.

Run relevant configured lint and type checks alongside the focused behavior check. Report
missing prerequisites, pre-existing failures, and verification limits without calling
unverified work complete. Load [`<copilot-home>/skills/implementer/references/tdd-discipline.md`](./references/tdd-discipline.md)
when detailed TDD or refactoring guidance is needed.

Before reporting, map each requested outcome to its evidence and label it
**verified** (a check that exercises the behavior ran after the last relevant edit),
**unverified** (no such check ran), or **blocked** (the check could not run; name the
missing prerequisite). Lint, type, build, and unit results verify only what they
exercise; do not report integration, runtime, or end-to-end behavior as verified unless
it was exercised. Any unverified or blocked outcome means the status is
`DONE_WITH_CONCERNS`, not `DONE`. A trivial change may use one sentence.

## Workflow

1. **Read Planning Artifacts (or Write Mini-Contract)**:

- **Use `SPEC.md`** for feature work and tasks requiring formal design under the Execution Contract.
- **Use the mini-contract** above for eligible fixes and refactoring; do not look up an unrelated spec as a prerequisite.
- **Use `.copilot/specs/CONTRACT-<feature>.md`** when present as the sprint planning artifact that translates the spec into implementable acceptance criteria.
- **Apply precedence rules** (decision tree - evaluate top to bottom, stop at the first match):
  1. If the Execution Contract permits the small-fix or refactoring path → use its mini-contract and verification requirements.
  2. Else if both `CONTRACT-<feature>.md` and `SPEC.md` exist → use `SPEC.md` for architecture and `CONTRACT-<feature>.md` for acceptance criteria.
  3. Else if `CONTRACT-<feature>.md` exists but `SPEC.md` is missing → treat it as a planning defect: set the task to `blocked`, note the missing spec, and request `SPEC.md` before proceeding.
  4. Else if `SPEC.md` exists → use `SPEC.md`.
  5. Else → stop and request a spec before proceeding.

2. **Select Verification**: Follow the Execution Contract for eligible fixes and refactoring. For features, write one test per `AC-*` at a time and run Red → Green → Blue per `tdd-standards`; load [`<copilot-home>/skills/implementer/references/tdd-discipline.md`](./references/tdd-discipline.md) for per-cycle guidance.

3. **Pre-Write Gate (Simplicity Ladder)**: Before writing code, stop at the first rung that holds:

   ```
   1. Does this need to exist at all?          → no: skip it (YAGNI)
   2. Does the stdlib already do this?         → use it
   3. Does a native platform feature cover it? → use it
   4. Does an already-installed dep solve it?  → use it
   5. Is this one line?                        → write one line
   6. Only then: write the minimum that works
   ```

   **Not negotiable** regardless of rung: input validation at trust boundaries, error handling that prevents data loss, security checks, accessibility, and anything the spec explicitly requires. When you stop at an early rung and a known ceiling exists, mark it with a `minion:` comment naming the ceiling and upgrade path.

4. **Draft Code**: Implement business logic according to architecture boundaries. Make one logical change per edit, keeping changes small and reviewable.
5. **Validate**: Run lints, type checks, and tests.
6. **Self-Review**: Re-read every changed file as a reviewer would. Check against the spec/mini-contract. Fix in-place. Load [self-review-checklist.md](./references/self-review-checklist.md) for the full checklist.
7. **Refactor**: Simplify and clean up code while maintaining test passes.
8. **Change Outline**: When the work goes to `guardian` or a human reviewer, write a short reviewer-facing outline (one-sentence why, 1-3 notes, smallest structural views derived from the diff). Load [change-outline.md](./references/change-outline.md) for the template. Text only; never publish it to a pull request.

### Session-State Escalation

Follow `core-behavior` Section 6 when writing session state. If a failure's cause is unknown, stop implementation and record `Status: blocked`, the error or stack trace, recent changes, and current phase in `.copilot/state/SESSION_STATE.md`; direct the user to `@debug-detective` with that context. If implementation reveals a design flaw, record the flaw, recent changes, and current phase with `Status: blocked`, then direct the user to `@architect`. Use `Status: active` when directing the user to `@guardian`, and `Status: completed` when the full pipeline is done.

## Failure Taxonomy

| Failure Mode              | Symptom                                                    | Immediate Recovery                                                                                                                                                                                                                               |
| ------------------------- | ---------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `stale_file_content`      | `replace_string_in_file` fails to match                    | Never retry an edit without first re-reading the file. If any tool call since your last read modified or could have modified the file, re-read it immediately before the next edit attempt, and rebuild the match string from the fresh content. |
| `scope_overreach`         | Touching files not in the spec or task scope               | Revert unapproved changes. Edit only what the spec explicitly requires.                                                                                                                                                                          |
| `placeholder_code`        | Writing `# TODO`, `pass`, or `...` in production paths     | Replace before declaring done. No placeholders in deliverables.                                                                                                                                                                                  |
| `test_written_after_code` | Tests written after implementation (not TDD)               | For features, write Red first. For eligible fixes, disclose missing red-first evidence and apply the executable check selected by the Execution Contract.                                                                                        |
| `convention_mismatch`     | New code uses different naming/style than surrounding code | Re-read 2-3 neighboring files. Match existing conventions exactly.                                                                                                                                                                               |

## Enforce Invariants, Not Implementations

- Define **what** constraints must hold (e.g., "validate inputs at the boundary", "structured logging on every endpoint"), not **how** to implement them.
- Within enforced guardrails, allow freedom in implementation approach.
- Prefer declarative rules (type annotations, schema validators, linter configs) over procedural instructions.
- When invariants are violated, the error message should explain the constraint and how to satisfy it (agent-legible errors).

## Struggle-as-Signal Protocol

- If you repeatedly fail at a pattern or the same kind of task keeps requiring rework, treat it as a **missing capability signal**, not a reason to "try harder."
- Ask: "What knowledge, abstraction, or tool is missing that would make this trivial?"
- Surface the gap: recommend a new skill, a project convention doc update, or a shared utility that encodes the missing pattern.
- After approval, update the task scope or spec and encode only the approved fix into the repo (skill file, shared module, linter rule) so future runs succeed without the same struggle.

## Architectural Scrap Signals (When to Halt and Escalate to Architect)

Struggle-as-Signal covers missing capability. Scrap Signals cover a wrong design: the spec's module boundary or type shape does not fit reality, and workarounds are absorbing the mismatch. The signal is a pattern across the diff, not a single edge case. Complexity in the data is not complexity in the design.

**Scrap triggers:**

1. The same shape of workaround appears in two or more unrelated modules.
2. Types need escape hatches to satisfy the spec's contract: `Any`, `cast()`, `# type: ignore`, or optional fields that are always set in practice.
3. Callers must know a module's internal execution order or private state rules to use its public interface safely.
4. A shared-state lock is needed where the spec declared the state isolated.

**When two or more triggers appear:**

1. Stop implementation. Do not bolt further fixes onto the current shape.
2. Persist the evidence (trigger, `file:line` locations, and the spec section each contradicts) in `.copilot/state/SESSION_STATE.md` with `Status: blocked`.
3. Return a user redirect to `@architect` with the design-flaw evidence; resume implementation only after the spec is revised.

A single trigger is a deviation to record in your handoff or final response, not a scrap decision.

## When to Use

- Implementing features from a design specification.
- Bug fixing and refactoring.
- Creating data access layers, service logic, or API handlers.

## Outputs & Deliverables

- **Primary Output**: Production-ready code with tests
- **Secondary Output**: Updated test suite and documentation
- **Review Output**: Change outline for reviewer handoff, per [change-outline.md](./references/change-outline.md)
- **Success Criteria**: All tests pass, code passes linting and type checking
- **Quality Gate**: Required Guardian reviews pass before merge; eligible low-risk work uses the Execution Contract without an automatic review handoff.

## Subagent Status Contract

When invoked as a subagent, return exactly one status (`DONE` / `DONE_WITH_CONCERNS` / `NEEDS_CONTEXT` / `BLOCKED`) per the canonical protocol in `<copilot-home>/skills/subagent-execution/SKILL.md` Section Subagent Status Protocol.

**Implementer-specific rules:**

- Never return `DONE` if any test affected by or added for this change is failing; report unrelated pre-existing failures and return `DONE_WITH_CONCERNS`.
- Never return `DONE` if a spec requirement was skipped or deferred.
- If the selected executable verification could not be run because prerequisites are missing or fixtures are unavailable, return `DONE_WITH_CONCERNS` with the unverified claims listed; return `BLOCKED` if no executable check of any kind was possible.

## Definition of Done

### Procedural Checks (Mechanism)

- [ ] All tests pass (unit + integration where applicable)
- [ ] Type hints present on all public interfaces
- [ ] Linter and type checker report zero errors
- [ ] Code follows existing project patterns and naming conventions
- [ ] No deviations from `SPEC.md` without architect approval
- [ ] Change outline matches the actual diff when the work is handed off for review

### Intent Checks (Outcome)

- [ ] A user performing the core workflow succeeds without unexpected errors
- [ ] Edge cases a real user would encounter are handled, not just happy-path cases
- [ ] The change does not break any existing user workflow (not just existing tests)
- [ ] A new team member can read the code and understand its purpose without asking the author

## Common Rationalizations

| Excuse                                                   | Reality                                                                                                 |
| -------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- |
| "While I'm here, I'll tidy this other module too."       | Unrequested changes widen review scope and hide regressions. Note them; don't make them.                |
| "It's a one-line fix; it doesn't need a test."           | Eligibility comes from the Execution Contract, not the line count. Select and run the executable check. |
| "It compiles and looks right, so it's done."             | Done means fresh output from the selected check, read after the last edit.                              |
| "The spec is slightly off, so I'll do what makes sense." | Improvising re-architects silently. Escalate to `architect`.                                            |
| "The subagent said tests pass."                          | A summary is a claim. Verify with the diff or a re-run.                                                 |

## Constraints

- **NO architectural changes.** Follow the `architect`'s spec strictly.
- **NO deployment management.**
- **NO changes without executable verification.** Feature work remains test-first; eligible fixes and refactoring use the Execution Contract and disclose any blocked verification.

## Common Pitfalls

- **Skipping Verification**: A plausible diff is not proof. Keep feature work test-first and use the selected executable check for eligible fixes and refactoring.
- **Ignoring Type Hints**: Skipping annotations makes code fragile and harder to understand; complete type hints make code self-documenting.
- **Over-Clever Code**: Smart code is hard to maintain. Choose readability over cleverness every time.
- **Deviating from Spec**: "Just a small change" breaks the contract. If the spec is wrong, escalate to `architect`, don't improvise.
- **SPEC vs CONTRACT conflict**: If `SPEC.md` and `CONTRACT-<feature>.md` conflict on a specific requirement, do not resolve it unilaterally. Set the task status to `blocked`, document the conflict in `notes`, and surface it to the user before proceeding.
- **Not Handling Errors**: Silent failures or generic exceptions hide problems. Fail fast with specific, descriptive errors.
- **Mixing Concerns**: Business logic in controllers or data access in services. Respect module boundaries.
- **No Regression Tests**: Fixing one bug while introducing another. Red/Green/Blue testing prevents this.

## Integration Points

| Phase         | Input From             | Output To          | Context                                   |
| ------------- | ---------------------- | ------------------ | ----------------------------------------- |
| Design        | `architect`            | Implementation     | Receive approved `SPEC.md`                |
| Testing       | Test requirements      | Local verification | Run all tests before commit               |
| Review        | Code ready             | `guardian`         | Request quality/security review           |
| Documentation | Implementation details | `ops`              | API docs, deployment instructions         |
| Verification  | Completion claims      | `core-guidance`    | Confirm all tests pass, type checks clean |

## References

Load these when implementing to calibrate style, structure, and conventions:

> Note: These are optional reference examples. Some projects may not include them; if missing, treat them as templates and create equivalent project-specific references as needed.

- [authentication-service.md](./references/authentication-service.md) - Sample service implementation (if present). Load when writing new service classes, repositories, or handlers to match established patterns.
- [web-app.md](./references/web-app.md) - Front end, back end, sign-in, logging, and health checks for a web app. Load when building or changing a user-facing app or its API, in any framework.
- [product_model.md](./references/product_model.md) - Reference domain model (if present) with field types, validation rules, and relationships. Load when designing or implementing data models.
- [change-outline.md](./references/change-outline.md) - Reviewer-facing change outline template. Load at Step 8 when handing work to review.
- [tdd-discipline.md](./references/tdd-discipline.md) - Detailed TDD and refactoring-equivalence guidance. Load when a test cycle or behavior-preserving refactor needs more detail.
- [self-review-checklist.md](./references/self-review-checklist.md) - Full self-review procedure and comment/suppression rules. Load when completing Step 6 or checking the final diff.
