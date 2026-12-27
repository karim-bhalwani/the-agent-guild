---
name: documentation-drift
description: "Compare existing documentation with current implementation and report evidence-backed drift. USE FOR: checking design documents, specifications, or README files against source code; auditing documentation inconsistencies. DO NOT USE FOR: creating project context (use context-engineer), designing new features (use architect), or reviewing code changes (use guardian)."
argument-hint: "[document or directory to compare with implementation]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.1"
  updated: "28-December-2026"
  dependencies: []
---

# Documentation Drift

Compare existing documents with current behavior without assuming that either is
the authority. Return a bounded, evidence-backed assessment for human triage.

## When to Use

- Check a README, existing specification, or design document against source.
- Find obsolete claims or material undocumented behavior in an agreed scope.

## When NOT to Use

- Creating or refreshing the Construct: use `context-engineer`.
- Designing a future feature: use `architect`.
- Reviewing a code change for defects: use `guardian`.

## Workflow

1. **Bound the assessment.** Identify the requested documents and implementation
   scope. If no target can be inferred, ask for it. Identify document status,
   version, and intended audience where available. Treat proposed, historical,
   superseded, or partially implemented designs as such; do not assume they
   describe current behavior. Done when: scope and applicable versions are clear
   or unresolved scope limits are recorded.
2. **Trace claims.** Read the documents and locate relevant entry points,
   configuration, contracts, implementation, and tests. Search beyond literal
   names for renamed or indirect behavior. Track searched locations and unread
   or unavailable sources. Do not execute repository code just to infer behavior.
   Done when: each checked claim has an evidence trail or is marked unverified.
3. **Compare in both directions.** Identify documented claims contradicted by
   current behavior and implementation behavior missing from documentation when
   the document's stated purpose makes it material. Treat expected future work
   as planned, not drift. A failed search is not proof of absence unless the
   relevant implementation scope was sufficiently examined. Done when: each
   candidate is classified as confirmed discrepancy, planned difference, or
   unverified, with no guesses presented as facts.
4. **Report for a decision.** For each confirmed discrepancy, provide the
   document location and claim, source location or bounded search evidence,
   impact, and a suggested next step. Cite a decision record before calling a
   deviation intentional. Do not assume code or documentation should change.
   List checked scope, omissions, unresolved status, and unverified candidates.
   If none were found, say "No discrepancies found in the checked scope", not
   that the entire project is consistent. Done when: the user can assess each
   finding and the limits of the assessment.

## Constraints

- Assessment is read-only. Do not change code, documents, or project context.
  Create a report file only if the user requests one.
- An implementation detail omitted from a high-level document is not
  automatically a defect.
- Tests and configuration are evidence, not proof that behavior ran in every
  environment. Record any environment or runtime behavior not verified.
- Do not infer a complete review from missing, unreadable, or unexamined files.

## Definition of Done

- [ ] Checked documents, implementation scope, and exclusions are named.
- [ ] Each confirmed discrepancy cites both sides or a bounded absence search.
- [ ] Planned differences and unverified candidates are not called confirmed drift.
- [ ] Findings and limitations are reported without making changes.
