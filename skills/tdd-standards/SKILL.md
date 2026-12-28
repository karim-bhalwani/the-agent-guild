---
name: tdd-standards
description: "Red/Green/Blue test-driven development standard with visible, spec-traced acceptance tests run by native test runners (pytest, Pester, node --test, Vitest/Jest, dotnet test). USE FOR: deriving tests from SPEC acceptance criteria, running the Red, Green and Blue cycle, recording TDD evidence, and reviewing test quality and anti-gaming. DO NOT USE FOR: writing the SPEC itself (use architect), choosing what to build (use brainstorming), writing the production code (use implementer), code-review gate decisions (use guardian), or debugging an unknown failure (use systematic-debugging)."
user-invocable: false
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.2"
  updated: "28-December-2026"
  dependencies: []
---

# TDD Standards Skill - Red, Green, Blue

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

> Version: 2.0.2 | Updated: 28-December-2026 | Architect: Karim Bhalwani

## Related Skills

This skill is a leaf standard: it loads no other skill. The skills below load it and own the surrounding workflow.

- `<copilot-home>/skills/architect/SKILL.md` - writes the acceptance criteria in `SPEC.md`
- `<copilot-home>/skills/implementer/SKILL.md` - execution contract and verification selection for implementation agents
- `<copilot-home>/skills/guardian/SKILL.md` - review gate that checks TDD evidence

## When to Load This Skill

- Architect is writing acceptance criteria in `SPEC.md`
- An implementation agent (`senior-developer`, `data-engineer`, `data-scientist`, `ai-engineer`) is about to change behavior
- A bug fix needs a reproducing test before the fix
- Guardian is reviewing an implementation and its tests

## Core Principle

**Tests are visible, written first from the spec, and proven to fail for the right reason before any production code is written.**

Acceptance tests are ordinary project tests. Every agent can read them, run them and improve them. Integrity
comes from spec traceability, observed Red failures, and Guardian review of test diffs - not from hiding files.

## Acceptance Criteria Contract

The Architect writes acceptance criteria inside `SPEC.md`, never in a separate hidden file.

- Each criterion has a stable ID (`AC-001`, `AC-002`, ...) and a Given/When/Then statement of user-observable behavior.
- Each criterion names its test level: `unit`, `integration`, or `e2e`.
- Each criterion states its expected values from an independent source: the requirement, a hand calculation, or a known-good fixture.
- Error and edge cases are criteria too (invalid input, empty data, permission denied, timeouts).
- Criteria describe what must be true from the user's perspective, not what functions should return. If a criterion leaves an implementation question open, sharpen it until a developer can write its failing test without asking.
- Use the minimum number of criteria that still covers every distinct user-facing success path, expected failure path, and boundary condition. REDUCTION is the exception: its redirect mini-contract has 1-2 criteria.

Implementation agents trace every test to a criterion by including the ID in the test name, docstring, or marker
(for example `test_ac_001_checkout_total_includes_ontario_tax`). See the worked pytest example in
[test-runners.md](./references/test-runners.md).

## The Cycle

Work in **vertical slices**: one criterion, one test, the minimal code, then the next criterion.
Never write all tests first and all code afterwards.

### Red - write one failing test

1. Write one test for one acceptance criterion through the public interface.
2. Run only that test with the project's native runner (see [test-runners.md](./references/test-runners.md)).
3. Confirm it fails **for the right reason**: an assertion about the expected behavior fails.
   Collection errors, import errors, syntax errors, missing fixtures, or a crash in test setup are **not** a valid Red.
   Add the minimal stub (signature, empty function) needed to reach the assertion, then re-run.
4. Record the command and the failing assertion line as Red evidence.

### Green - make it pass minimally

1. Write the least production code that makes the failing test pass. No speculative features.
2. Run the test, then the full affected suite. Everything must pass.
3. Do not edit the test to reach Green. If the test itself was wrong, stop, fix the test, return to Red,
   and record the correction in the evidence with the reason.

### Blue - refactor safely

1. Improve names, structure and duplication in production **and** test code without changing behavior.
2. Re-run the full affected suite after each meaningful change; it must stay green.
3. Run the project's linters and type checkers (for Python: `uv run ruff check .` and `uv run ty check`).
4. **Never refactor while Red.**

Repeat Red → Green → Blue for the next criterion until every acceptance criterion has a passing test.

## Bug Fixes

Red is a test that reproduces the reported defect and fails on the current code. Green is the fix.
Blue removes any duplication the fix introduced. The reproducing test stays in the suite as a regression guard.

## Choosing the Kind of Test

Example tests are the default. Add one of these when a few examples cannot represent the behavior:

- **Property test** - when a rule must hold for many inputs: round trips (`parse(format(x)) == x`), ordering, totals that must balance, limits, idempotence. State the rule in the criterion and let the tool generate the inputs.
- **Differential test** - when a trusted second answer exists: the old implementation during a rewrite or migration, a reference library, or a slower but obvious version. Run both on the same inputs and compare.

Both kinds follow Red, Green, Blue. For a differential test on behavior that must not change, Red is replaced by the deliberate-change check in the implementer's `references/tdd-discipline.md`. Keep each failing input as a normal example test. Fix the random seed, or log it, so a failure can be repeated. See [test-runners.md](./references/test-runners.md#property-and-differential-tests) for tools.

## Anti-Gaming Rules

These rules replace hidden test files as the defense against test gaming. Guardian enforces them.

- **No tautological expectations** - never derive expected values by running the code under test.
- **No special-casing** - production code must not branch on test inputs, test names, or environment flags set only by tests.
- **No weakening** - do not delete tests, loosen assertions, add `skip`/`xfail`/`.only`/`-Skip`, or broaden tolerances to reach Green.
- **No mocking the unit under test** - mock only true external boundaries (network, clock, third-party services).
- **No unexplained test edits after Red** - any change to a test written in this cycle is recorded with its reason.
- **Coverage is not the goal** - every acceptance criterion has at least one meaningful assertion that independently establishes the criterion; line coverage is secondary.

## Exemptions

TDD applies to behavior changes. Record `TDD: not applicable - <reason>` in the evidence when the change is:

- documentation or comments only
- configuration with no executable behavior change
- a throwaway exploratory spike that will not be merged

Behavior-preserving refactors use the baseline-and-replay procedure in the implementer's
`references/tdd-discipline.md` instead of new Red tests.

## TDD Evidence

Implementation agents include a **TDD Evidence** section in the report they provide to Guardian using
[tdd-evidence.md](./templates/tdd-evidence.md). It lists, per acceptance criterion: the test, the Red command and
failure reason, the Green command and result, and the Blue checks.

## Guardian Review

Guardian:

1. Confirms every `AC-*` in `SPEC.md` maps to at least one test, and reports unmapped criteria as High severity.
2. Confirms TDD Evidence lists the full affected-suite command and result. If either is missing, marks it "not executed by Guardian" and asks the user or orchestrator to run it.
3. Reviews test diffs for anti-gaming violations; any violation is High severity and blocks the gate.
4. Spot-checks one Red claim by reading the diff.

## Definition of Done

- [ ] Every acceptance criterion in `SPEC.md` has an ID, Given/When/Then, and test level
- [ ] Every criterion maps to at least one visible test that references its ID
- [ ] Each test was observed failing for the right reason before production code was written
- [ ] Full affected suite passes with the native runner; linters and type checkers pass
- [ ] TDD Evidence section completed, including any exemption with its reason
- [ ] No anti-gaming violations in the test diff

## Common Rationalizations

| Excuse                                                 | Reality                                                                                                                       |
| ------------------------------------------------------ | ----------------------------------------------------------------------------------------------------------------------------- |
| "I already know it fails; running Red is a formality." | An unobserved Red may be failing for the wrong reason, or not at all. Run it and record the reason.                           |
| "I'll write the tests after; the code is obvious."     | Tests written after the code describe the code, not the criterion. They pass by construction.                                 |
| "The test was wrong, so I adjusted it to pass."        | A wrong test is a spec question. Record the reason, or ask the architect, before changing it.                                 |
| "This change is too small for TDD."                    | Behavior changes are never exempt. Eligible fixes follow the implementer's Execution Contract and record why Red was skipped. |
| "The suite was green earlier."                         | Evidence from before the last change is stale. Re-run the affected suite.                                                     |

## Constraints

- Does NOT hide tests or restrict which agents may read them
- Does NOT add hooks; enforcement is evidence plus Guardian review
- Does NOT replace integration or end-to-end tests where the spec requires them
- Does NOT mandate a specific runner beyond the project's native one

## References

- [Test Runners](./references/test-runners.md) - Native runner commands for Red, Green and Blue by language
- [TDD Evidence Template](templates/tdd-evidence.md) - Evidence format for handoff and review

<!-- output-template: templates/tdd-evidence.md -->
