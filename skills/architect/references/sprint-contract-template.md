# Sprint Contract Template

> Version: 2.0.4 | Updated: 31-December-2026 | Architect: Karim Bhalwani |

Used by the Architect's sprint-contract workflow. The contract is a design-time simulation of the builder/Guardian negotiation that catches ambiguity before code is written. No code or review is produced here.

## Phase 1: Builder Proposes Contract

Acting as the **builder**, extract from the spec:

1. **Deliverables** - List each concrete output (file, endpoint, module, migration) the builder will produce.
2. **Acceptance criteria** - For each deliverable, map the `AC-NNN` criteria from the spec's Acceptance Criteria section (per the `tdd-standards` skill). Add any missing criterion as a new `AC-NNN` ID in the spec first, using the format:
   - `AC-NNN: GIVEN [precondition] WHEN [action] THEN [observable result]`
3. **Out of scope** - Explicitly list what this sprint will NOT touch (prevents scope creep during implementation).
4. **Error scenarios** - For each deliverable, list at least one failure mode and how the system should behave.
5. **Verification method** - For each criterion: the test level (`unit`, `integration`, `e2e`) of the visible test that will reference its ID, or a manual check or lint rule where a test is not applicable.

## Phase 2: Guardian Reviews Contract

Switch perspective to **Guardian** and review the proposed contract against this checklist:

- [ ] **Coverage**: Does every spec requirement map to at least one acceptance criterion?
- [ ] **Testability**: Is every criterion objectively verifiable (no "should work well" or "handles errors appropriately")?
- [ ] **Completeness**: Are error paths and edge cases covered, not just happy paths?
- [ ] **Feasibility**: Can the verification methods actually be implemented with the project's test infrastructure?
- [ ] **Missing scenarios**: Are there spec requirements with no corresponding criterion?

For each gap found, propose a specific fix (add criterion, sharpen wording, add error scenario).

## Phase 3: Finalised Contract

Produce the agreed contract using the layout below. Save to `.copilot/specs/CONTRACT-<feature>.md` (alongside the spec).

```markdown
# Sprint Contract: <feature>

**Date**: YYYY-MM-DD
**Spec**: [path to spec file]
**Builder**: [agent name]
**Reviewer**: Guardian

## Deliverables

| #   | Deliverable | Files   | Status      |
| --- | ----------- | ------- | ----------- |
| 1   | [name]      | [paths] | not-started |

## Acceptance Criteria

| AC     | Deliverable | Criterion                | Verification | Status       |
| ------ | ----------- | ------------------------ | ------------ | ------------ |
| AC-001 | [ref]       | GIVEN... WHEN... THEN... | unit test    | not-verified |

## Out of Scope

- [item 1]

## Error Scenarios

| #   | Scenario | Expected Behavior | Verification |
| --- | -------- | ----------------- | ------------ |
| 1   | [desc]   | [behavior]        | [method]     |
```

## After the Contract Is Agreed

- Builder references the contract during implementation (not just the spec) and runs Red → Green → Blue per criterion (`tdd-standards`).
- Guardian uses the Acceptance Criteria as the scope-audit checklist during review.
- After implementation, update each criterion's `Status` to `verified` or `failed`.
- Doer/Judge separation is preserved: this prompt only negotiates the contract; actual building and reviewing happen in their own agents.
