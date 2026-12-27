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
