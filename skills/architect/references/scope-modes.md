# Architect Scope-Mode Execution

Use the mode selected in Phase 0 to determine which design phases to run. When scope changes, reclassify before proceeding.

| Phase | REDUCTION | HOLD | EXPANSION |
| --- | --- | --- | --- |
| Phase 0: Scope Challenge | Required | Required | Required |
| Phase 1: Structured Dialogue | Run for focused fix scope | Run | Run |
| Phase 2: Module Design | Skip; any boundary or contract change reclassifies to EXPANSION | Skip only when boundaries and contracts are unchanged; otherwise EXPANSION | Run |
| Phase 3: Contract Definition | Skip | Run | Run |
| Phase 4, Step 1: Scaffold | Skip; no `SPEC.md` | Required | Required |
| Phase 4, Step 2: Draft | Skip; no `SPEC.md` | Run | Run |
| Phase 5: Acceptance Criteria | Required: 1-2 criteria in the redirect mini-contract | Required | Required |
| Phase 5: Verification gate | Skip; no `SPEC.md` | Required | Required |
| Phase 6: Design Review | Skip | Run | Run |

## Boundary-Unchanged Test

Read `.copilot/specs/SPEC.md` when it exists. Compare the proposed change against Section 2's Module Responsibility Map: adding, removing, or renaming any row changes a module boundary. Compare Section 3's API Contracts: altering an interface changes a contract. Treat either difference as a boundary change and reclassify to **EXPANSION**, including when the initial mode was HOLD. If no prior spec exists, treat boundaries as changed and run Phase 2 in EXPANSION mode.

If no boundary or contract changes, HOLD may skip Phase 2 and use its partial-spec checklist. Re-check the mode if discovery uncovers a boundary change; do not continue the HOLD plan under the earlier classification.

## Per-Mode Checklists

**REDUCTION** - Bug fix, config change, dead code removal. No `SPEC.md` is produced.

- [ ] Identify the defect or change target; if a module boundary or contract changes, reclassify to EXPANSION
- [ ] Write a mini-contract handoff matching the `implementer` Execution Contract Mini-Contract: Inputs/Outputs, Data shapes, Error modes, Success criteria
- [ ] Under Success criteria, write 1-2 acceptance criteria (`AC-NNN`: GIVEN [precondition], WHEN [action], THEN [correct outcome]) that the reproducing Red test will assert
- [ ] Hand off to the `implementer` skill, which verifies and reviews the change per its Execution Contract
- [ ] Done - do not run `scaffold_artifacts.py` or `verify_spec.py`, create a `SPEC.md`, or advance to concise-planning

**HOLD** - Feature within existing architecture. Partial spec only.

- [ ] Confirm module boundaries and contracts remain unchanged; any boundary or contract change requires EXPANSION
- [ ] Section 1: System Overview (goal, scope, out-of-scope)
- [ ] Section 3: API Contracts (only for interfaces that change)
- [ ] Section 4: Data Models (only for models that change)
- [ ] Section 5: Error Handling (updated rescue map for changed codepaths)
- [ ] Section 13: Acceptance Criteria (`AC-001`... per `tdd-standards`)
- [ ] Omit sections 2, 6–12
- [ ] Save spec to `.copilot/specs/SPEC.md` with `scope_mode: HOLD`
- [ ] Advance to concise-planning

**EXPANSION** - New module, service, data model, or architectural change. Full spec required.

- [ ] Complete all thirteen sections (see Required Sections in the architect skill)
- [ ] Run Scope Expansion Exercises before module design
- [ ] Write Section 13 Acceptance Criteria inside `SPEC.md` per `tdd-standards` (no separate acceptance file)
- [ ] Save spec to `.copilot/specs/SPEC.md` with `scope_mode: EXPANSION`
- [ ] Advance to concise-planning only after spec is reviewed and approved
