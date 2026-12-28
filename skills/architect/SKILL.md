---
name: architect
description: "Author the formal SPEC.md once intent is aligned: module boundaries, API contracts, data models. USE FOR: writing or revising SPEC.md and architectural specifications. DO NOT USE FOR: open-ended ideation (use brainstorming), task checklists (use concise-planning), or writing code (use implementer)."
argument-hint: "[system component to design]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.2"
  updated: "28-December-2026"
  dependencies: ["brainstorming", "tdd-standards"]
---

# Architect Skill - System Design & Specification

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

> Version: 2.0.2 | Updated: 28-December-2026 | Architect: Karim Bhalwani | Deps: brainstorming, tdd-standards

> **Pipeline position**: **specify** (2 of 4) - `brainstorming` -> **`architect`** -> `concise-planning` -> `implementer`. This skill produces `.copilot/specs/SPEC.md`. It runs AFTER `brainstorming` has aligned intent and BEFORE `concise-planning` sequences execution.

> **Brainstorming gate**: If no brainstorming artifact or documented intent alignment is provided by the user, pause and respond: "This skill requires a completed brainstorming session. Please run the brainstorming skill first and share the output before proceeding." Do not begin scope determination or spec authoring.
>
> **Exception**: If the request is clearly a bug fix, config change, or dead code removal (REDUCTION), skip the brainstorming gate, write no `SPEC.md`, and hand off a concise mini-contract with 1-2 acceptance criteria to the `implementer` skill (see the REDUCTION checklist below).

## Dependencies

Load the following via `read_file` before using this skill. Skills marked ★ have `disable-model-invocation: true` and cannot self-invoke - they **must** be loaded explicitly.

- `<copilot-home>/skills/brainstorming/SKILL.md` - requirement exploration and idea-to-design dialogue
- ★ `<copilot-home>/skills/tdd-standards/SKILL.md` - load when writing the Acceptance Criteria section (AC IDs, Given/When/Then, test level, independent expected values) that implementation agents turn into Red/Green/Blue tests

## Overview

The Architect skill focuses on the "What" and "Where" of a system, rather than the "How." It is used to design robust, scalable, and maintainable software architectures using black-box principles.

## Core Principles

1. **Black Box Interfaces**: Modules are defined by what they do, hiding how they do it.
2. **Replaceable Components**: Design modules so they can be rewritten from scratch using only their interface.
3. **Single Responsibility**: One module = one clear purpose.
4. **Primitive-First Design**: Identify core data types (primitives) and design the system around their flow.
5. **Human-Centric**: Optimize designs for cognitive load - one developer should be able to understand any single module.

## Workflow

0. **Scope Challenge**: Determine scope mode (REDUCTION / HOLD / EXPANSION) before any design work. If REDUCTION: no `SPEC.md` is produced; write a mini-contract handoff with 1-2 acceptance criteria and hand off to the `implementer` skill. If HOLD: produce sections 1, 3, 4, 5, and 13 only (see per-mode checklist below). If EXPANSION: run the full workflow including Scope Expansion Exercises.
1. **Understand**: Analyze requirements and identify core business logic primitives.
2. **Define Boundaries**: Determine where modules start and end.
3. **Design Contracts**: Define API endpoints, data models, and interface protocols.
4. **Map Dependencies**: Ensure no circular dependencies exist (Dry-run Dependency Map).
5. **Output Specification**: Produce a `SPEC.md` that serves as the source of truth for implementation.
5b. **Design Review** (HOLD and EXPANSION): after drafting and before requesting user approval, perform the Design Review below and present the report using `templates/design-review-report.md`. Do not request approval while Gate Status is Blocked or Needs Rework.
6. **Save Specification**: Save the completed `SPEC.md` to `.copilot/specs/SPEC.md` so downstream agents (Guardian, Developer) can locate it outside the conversation context.

### Scope Modes

| Mode | When | Examples | Design Depth |
| --- | --- | --- | --- |
| **REDUCTION** | Bug fix, config change, or dead-code removal that simplifies the system | Fix a null dereference; remove dead code; adjust a local configuration value | No `SPEC.md`; give the user an implementer redirect with a mini-contract and 1-2 `AC-NNN` criteria. If a module boundary or contract changes, reclassify to EXPANSION. |
| **HOLD** | Work remains within existing module boundaries and contracts | Change validation within an existing service; modify an internal pipeline stage without changing its interface | Partial spec: sections 1, 3, 4, 5, and 13. Any module-boundary or contract change reclassifies to EXPANSION. |
| **EXPANSION** | A new module, service, data model, API, or cross-cutting architectural change | Add a service or table; create an endpoint; introduce a RAG pipeline or OAuth | Full spec and Scope Expansion Exercises. |

Load [the scope-mode execution and boundary reference](references/scope-modes.md) when determining the phase checklist or whether boundaries are unchanged.

### Per-Mode Checklists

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

- [ ] Complete all thirteen sections (see Mandatory Output below)
- [ ] Run Scope Expansion Exercises before module design
- [ ] Write Section 13 Acceptance Criteria inside `SPEC.md` per `tdd-standards` (no separate acceptance file)
- [ ] Save spec to `.copilot/specs/SPEC.md` with `scope_mode: EXPANSION`
- [ ] Advance to concise-planning only after spec is reviewed and approved

### Scope Expansion Exercises (EXPANSION mode only)

Before module design, answer these product-lens questions to surface assumptions:

1. **10x Check**: If this needed 10x load/users/data, would we design it the same? What breaks?
2. **Platonic Ideal**: What does the perfect version look like? What compromises are we making and why?
3. **Do-Nothing Test**: What happens if we don't build this? What is the cost of inaction?
4. **Dream State Mapping**: Describe the ideal user experience. Work backwards to system design.

Document answers in the spec as an unnumbered `## Scope Analysis` subsection at the end of Section 1 (System Overview), immediately before Section 2 (Module Boundaries). Do not renumber the 13 sections.

## Specification Drafting and Revision

Before writing spec content, run `uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/architect/scripts/scaffold_artifacts.py"`. A **stub** has only the scaffold placeholder header or empty section headings and no authored content below the Version/Status/Date header. Resolve the result as follows:

| Script result | File state | Required action |
| --- | --- | --- |
| Non-zero exit or script not found | Any | Create an empty `SPEC.md` only if the file does not already exist; otherwise leave it untouched and evaluate its state. Record a warning in session state. Do not block on the scaffold failure. |
| Exit code 0 | Non-stub content | Do not overwrite. Show the existing version, date, and last author from its header; ask whether to revise it or start a new spec, then wait. If the user chooses to start a new spec, first move the existing file to `.copilot/specs/archive/SPEC-<version>-<YYYY-MM-DD>.md`, confirm the archive path to the user, then scaffold a fresh `.copilot/specs/SPEC.md`. |
| Exit code 0 | Stub or empty | Proceed with drafting. |

Classify decisions affecting module boundaries, data contracts, technology selection, or security posture as **MAJOR**: document rationale and alternatives. Other decisions are **MINOR**: rationale is required only when deviating from official style guides or documented framework/language conventions.

Always save the approved draft to `.copilot/specs/SPEC.md`. If saving fails, return the full spec as a fenced Markdown block and tell the user to save it to that exact path.

## Mandatory Output: `SPEC.md` Template

Load the template that matches your scope mode (determined in Step 0):

- **REDUCTION**: no `SPEC.md` and no template. Write the mini-contract handoff with 1-2 acceptance criteria (see the REDUCTION checklist above).
- **HOLD**: load [references/spec-hold-template.md](references/spec-hold-template.md) - frontmatter + sections 1, 3, 4, 5, and 13 only. Omit sections 2, 6–12. Reclassify to EXPANSION if the feature introduces a new module boundary or data model change.
- **EXPANSION**: load [references/spec-template.md](references/spec-template.md) - frontmatter + all 13 sections, including the Error & Rescue Map. Run Scope Expansion Exercises first.

For a worked example spec, see [references/SPEC.md](references/SPEC.md). Use the mode-specific templates above when authoring a specification.

## When to Use

- Starting a new feature.
- Major system refactors.
- Defining database schemas or API contracts.
- Identifying and isolating system risks.

## Outputs & Deliverables

- **Primary Output**: `SPEC.md` - Technical specification document for HOLD and EXPANSION modes; REDUCTION produces only a mini-contract handoff with 1-2 acceptance criteria
- **Success Criteria**: Advance to concise-planning only after the user explicitly approves the spec in conversation
- **Quality Gate**: The user explicitly approves the specification in conversation

## Standards & Best Practices

### Boring Technology Bias

- **Prefer stable, well-established technologies** over novel or bleeding-edge alternatives. Technologies described as "boring" (mature APIs, broad community support, extensive documentation) are easier for agents to reason about because they are well-represented in LLM training data.
- **Composability and API stability** matter more than feature novelty. A dependency the agent can fully internalize and reason about in-repo is worth more than a flashy library with sparse docs.
- **When in doubt, reimplement small utilities** rather than pulling in opaque upstream packages. A tightly integrated helper with full test coverage and predictable behavior beats a generic third-party package the agent cannot inspect or reason about.
- This is not anti-innovation - it is risk-aware. Novel dependencies increase the surface area where agents guess instead of reason.

### Black Box Design

- Define each module by its input, output, and error contract, not its implementation; internals are irrelevant to consumers.
- Give each module one clear responsibility and make it replaceable without changing its dependents.
- Test at the contract boundary, not the implementation.

### Data Flow Architecture

- Identify core business primitives early
- Map data transformations through the system
- Ensure no circular dependencies in the dependency graph

### Spec Before Code

Do not begin implementation without an approved spec. Document rationale for each major design decision, and revise the spec before implementation resumes when constraints change.

## Definition of Done

### Required Sections (EXPANSION Mode: All 13 Must Be Present)

**System Design & Structure**

- [ ] 1. System Overview: goal, scope, business primitives, out-of-scope boundaries
- [ ] 2. Module Boundaries: directory layout, one-sentence test, Mermaid diagram
- [ ] 3. API Contracts: method, path, payload, response, error codes (RFC 7807)
- [ ] 4. Data Models: schemas with field types, nullability, validation, indexes

**Quality, Safety & Deployment**

- [ ] 5. Error Handling: taxonomy, rescue map, retry strategy, logging obligations
- [ ] 6. Security Considerations: auth, trust boundaries, threat surface (STRIDE)
- [ ] 7. Performance Requirements: latency targets (p50/p95/p99), bottlenecks
- [ ] 8. Testing Strategy: coverage target, integration boundaries, CI tier
- [ ] 9. Deployment Considerations: environment, config, migration, rollback

**Decision & Risk Management**

- [ ] 10. Open Questions: unresolved decisions with owner and deadline
- [ ] 11. Risks: likelihood, impact, and mitigation per risk
- [ ] 12. Deferred Decisions: rationale, revisit criteria, owner
- [ ] 13. Acceptance Criteria: inline `AC-001`... entries with Given/When/Then, test level, and independent expected values (per `tdd-standards`)

### Design Quality Gates

**Architecture & Dependencies**

- [ ] Dependency graph verified acyclic (no circular dependencies)
- [ ] Replaceability confirmed: modules can be reimplemented from interface alone
- [ ] Every module passes "one-sentence description" test

**Specification Completeness**

- [ ] Error & Rescue Map complete (every codepath → failure mode → rescue action)
- [ ] No critical gaps in Error & Rescue Map (rows with RESCUED=N must be resolved)
- [ ] All API interfaces include RFC 7807 error response format
- [ ] Data models specify read schema and write schema separately where they differ

### Artifact & Approval

- [ ] Specification saved to `.copilot/specs/SPEC.md` for downstream agent access
- [ ] Every acceptance criterion has an `AC-NNN` ID, Given/When/Then, test level, and an expected value from an independent source (requirement, hand calculation, or known-good fixture); error and edge cases are criteria too
- [ ] `spec_schema_version` declared in SPEC frontmatter and listed in `SUPPORTED_SCHEMA_VERSIONS` in `<copilot-home>/skills/schema_versions.py`
- [ ] Advance to concise-planning only after the user explicitly approves the spec in conversation

## Constraints

- **NO implementation code.** Snippets for interfaces or data models only.
- **NO testing logic.** Acceptance criteria state observable behavior and expected values; implementation agents write the tests (Red/Green/Blue per `tdd-standards`).
- **NO deployment configs.**

## Common Pitfalls

- **Over-Engineering**: Designing for every possible future scenario. Start with the simplest design that solves today's problem; refactor when needs emerge.
- **God Modules**: Creating one massive module instead of breaking concerns. Single Responsibility is non-negotiable.
- **Circular Dependencies**: Not catching these during design leads to unmaintainable code. Always verify the dependency graph is acyclic.
- **Unclear Module Boundaries**: When developers can't explain what a module does in one sentence, the boundary is fuzzy. Refactor immediately.
- **Missing API Contracts**: Vague interfaces lead to integration errors downstream. Always document input/output types, validation rules, and error responses.
- **Ignoring Primitive Selection**: Choosing the wrong core data types cascades through the entire design. Validate primitives early.

## Integration Points

| Phase          | Input From              | Output To                         | Context                                      |
| -------------- | ----------------------- | --------------------------------- | -------------------------------------------- |
| Discovery      | `brainstorming`         | This spec                         | Understand requirements and constraints      |
| Specification  | Core business logic     | `implementer`, `data-engineering` | Implement according to spec                  |
| Acceptance     | Section 13 criteria     | `tdd-standards`                   | Criteria become visible Red/Green/Blue tests |
| Validation     | N/A                     | `guardian`                        | Review for security and patterns             |
| Operations     | Deployment requirements | `ops`                             | Infrastructure needs based on architecture   |
| Query/Analysis | Data model from spec    | `data-analyst`                    | Query database based on approved data model  |

## Design Review

Probe the spec for single points of failure, missing error paths, scalability limits, and assumptions. Screen Module Boundaries and the Caller Usage Sketch against `design-red-flags.md`; an unrecorded red flag on a new public boundary is at least Medium.

Use severity levels **Critical**, **High**, **Medium**, and **Low**. Gate Status is **Blocked** for any Critical finding; **Needs Rework** if there is no Critical but at least one High; otherwise **Approved**. Revise on Needs Rework; stop for human resolution on Blocked. After approval, ensure the saved spec contains the final reviewed version.

Critical means the design cannot ship without redesign, such as a data-loss path or missing authentication boundary.

Use [the Design Review Report template](templates/design-review-report.md) when preparing the report.
Load when conducting a Design Review.
<!-- output-template: templates/design-review-report.md -->

## References

Load these when generating specifications and API contracts:

### Reference Documents

- [SPEC.md](./references/SPEC.md) - Worked example specification. Refer to it for an example; do not use it as a template. Load the mode-specific template above when authoring a specification.
- [spec-template.md](./references/spec-template.md) - Standard specification template.
- [spec-hold-template.md](./references/spec-hold-template.md) - Lightweight specification template for HOLD mode changes.
- [design-red-flags.md](./references/design-red-flags.md) - Eight design red flags (shallow module, information leakage, temporal decomposition, pass-through method, split ownership, two ways to do one task, importable internals, hand-synced list). Load when defining module boundaries and the Caller Usage Sketch, and during Design Review.
- [api-specification.md](./references/api-specification.md) - API contract template with OpenAPI-style schemas. Load when designing REST, gRPC, or event-driven interfaces.
- `<copilot-home>/skills/ops/references/azure-containers.md` and `<copilot-home>/skills/implementer/references/web-app.md` - Hosting choice and zero trust on Azure, and sign-in, layers, and logging for web apps. Load when a spec covers either; decide sign-in and data access in the first version.
- [sprint-contract-template.md](./references/sprint-contract-template.md) - Builder/Guardian sprint-contract negotiation template. Load when running `/sprint-contract` to surface ambiguity between the spec and the implementation plan before coding starts.
- [scope-modes.md](references/scope-modes.md) - Phase execution by scope mode and the module-boundary test. Load when choosing scope-mode phases or checking whether boundaries changed.

### Templates

- [design-review-report.md](templates/design-review-report.md) - Report structure for the Design Reviewer. Load when conducting a Design Review.

### Scripts

- [scaffold_spec.py](./scripts/scaffold_spec.py) - Specification document scaffolder (programmatic). Run to generate a pre-structured `SPEC.md` with all required sections and `TODO` markers for a named module. Use when you want a richer programmatic template.
- [scaffold_artifacts.py](./scripts/scaffold_artifacts.py) - On-disk artifact scaffolder. Creates `.copilot/specs/SPEC.md` as a stub following the 13-section template, with the Acceptance Criteria table in Section 13. Not used in REDUCTION mode. Run at Workflow step 5 (Output Specification), before writing spec content, to guarantee the spec file exists before being filled. Mirrors the brownfield/greenfield Construct scaffold pattern.
- [verify_spec.py](./scripts/verify_spec.py) - Structural gate. Run before implementation handoff; requires completed Acceptance Criteria table rows. Review the spec and criteria separately for correctness.

<!-- deterministic-operation: scripts/verify_spec.py -->
<!-- deterministic-operation: scripts/scaffold_artifacts.py -->
<!-- deterministic-operation: scripts/scaffold_spec.py -->
