# TDD And Refactoring Verification

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

Eligibility and verification selection are owned by
[`<copilot-home>/skills/implementer/SKILL.md`](../SKILL.md#execution-contract). This reference adds
execution detail; it does not authorize a shortcut or change review requirements. The
Red/Green/Blue standard itself (acceptance-criteria tracing, native runners, anti-gaming rules,
and the TDD Evidence handoff) is owned by
[`<copilot-home>/skills/tdd-standards/SKILL.md`](../../tdd-standards/SKILL.md).

## Red/Green/Blue

Follow the cycle and the anti-gaming rules in `tdd-standards`. This page adds two points.

Before the first cycle, agree the seam: the public interface the tests will call. If no seam exists without mocking internal collaborators, report it before writing tests.

Test through that interface only, and describe behavior, not implementation. Take cases from the `AC-*` criteria and the sprint contract's error scenarios. A test that mocks internal collaborators breaks on refactors that change nothing.

## Behavior-Preserving Refactoring

State the behavior that must remain identical and capture a baseline before restructuring.
Call the public interface with representative fixtures and record the observable result.
Existing tests can be the baseline when they assert the relevant behavior. When both versions can
run side by side, use a differential test: the same inputs through the old and the new code.

Replay the same inputs, fixtures, and environment after each meaningful structural change.
Compare output, exit code, persistence, or decisions as relevant. List any nondeterministic
fields and justify their normalization before the comparison; never remove a meaningful
difference to obtain a pass.

Before claiming equivalence, prove the check is sensitive to the invariant: in a disposable
scratch copy outside the working tree, introduce one deliberate behavior change covered by
the check and confirm that the same check fails. Never inject the canary into the working
tree. If a safe, representative canary is not feasible, report the equivalence as unproven.
Compilation and unchanged test counts alone do not demonstrate equivalence. Repair a mismatch
within the scoped refactor or report it; do not weaken the expected result. Report discovered
defects separately unless the user approves a behavior-changing scope update.
