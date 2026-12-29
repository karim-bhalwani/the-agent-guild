---
name: concise-planning
description: "Turn an approved design into an atomic, ordered checklist; step 3 of brainstorming → architect → concise-planning → implementer. USE FOR: sequencing tasks and writing implementation plans. DO NOT USE FOR: deciding what to build (use brainstorming), module or API design (use architect), code (use implementer), or multi-subagent dispatch (use subagent-execution)."
argument-hint: "[task to plan]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.2"
  updated: "28-December-2026"
  dependencies: []
---

# Concise Planning

> Version: 2.0.2 | Updated: 28-December-2026 | Architect: Karim Bhalwani | Deps: none

> **Pipeline position**: **sequence** (3 of 4) - `brainstorming` -> `architect` -> **`concise-planning`** -> `implementer`. This skill produces a verb-first checklist. It runs AFTER design is approved and BEFORE code is written.

## Goal

Turn a user request into a **single, actionable plan** with atomic steps.

## Execution Order

Run all phases in this sequence. Do not skip or reorder.

1. **Scope Check** - complete these sub-steps before writing action items:

- **Scan Context** - read `README.md`, docs, and relevant code files; identify constraints such as language, frameworks, and tests.
- **Minimal Interaction** - ask at most 1-2 prioritized questions, only when truly blocking. Combine related blocking gaps into one question and make reasonable assumptions for non-blocking unknowns.
- **Evaluate Scope** - evaluate scope breadth and completeness using the Scope Check questions below.

2. **Generate Plan** - produce the plan using the template below.
3. **Annotate** - label each action item `[SEQ]` or `[PAR]`, assign its step ID, and append `(depends on: <step ids>)`; use `(depends on: none)` for the first step and any other item with no dependencies.
4. **Plan Self-Review** - verify all five checks before presenting.

Use the following plan structure:

- **Approach**: 1-3 sentences on what and why.
- **Scope**: Bullet points for "In" and "Out".
- **Action Items**: A list of 6-10 atomic, ordered tasks (Verb-first). The plan template below shows the minimum 6-step structure; expand beyond 6 steps only for a further slice or for a discovery, migration, or rollback step that cannot be merged with an existing step, up to a maximum of 10.
- **Validation**: Every slice names its own check, and one later item runs the full affected suite.

## Plan Template

```markdown
# Plan

<High-level approach>

## Scope

- In:
- Out:

## Action Items

[ ] [SEQ] 1. <Prepare: smallest setup the first slice needs> (depends on: none)
[ ] [SEQ] 2. <Slice 1: thinnest behavior that works end to end> - AC-001; check: <command> (depends on: 1)
[ ] [PAR] 3. <Slice 2: next behavior> - AC-002; check: <command> (depends on: 2)
[ ] [PAR] 4. <Slice 3: failure or edge behavior> - AC-003; check: <command> (depends on: 2)
[ ] [SEQ] 5. <Verify: commands for the affected suite, linter, and type checker> (depends on: 2, 3, 4)
[ ] [SEQ] 6. <Review and rollout or commit> (depends on: 5)

## Open Questions

- <Question 1 (max 3)>
```

## Checklist Guidelines

- **Atomic**: Each step should be a single logical unit of work.
- **Vertical slices**: For behavior changes, one step delivers one observable behavior through every layer it touches, together with its test, and names its `AC-*`. Do not plan all models, then all services, then all tests: `tdd-standards` requires slices, and a layered plan shows nothing working until the end. Setup, migration, and rollout steps are the exception.
- **Verb-first**: "Add...", "Refactor...", "Verify...".
- **Concrete**: Name specific files or modules when possible.

## No Placeholders - Iron Law

> **Every action item must be immediately executable by the implementer without further clarification.**

The following patterns are **forbidden** anywhere in a plan:

| Forbidden Pattern                | Why                                | Replace With                                             |
| -------------------------------- | ---------------------------------- | -------------------------------------------------------- |
| `TBD` / `TODO`                   | Deferred decision, not a plan step | Resolve now or add to Open Questions                     |
| `implement the function`         | No file path, no signature         | `Add \`calculate_total()\` to \`src/billing/totals.py\`` |
| `similar to Task N`              | Relies on copy-paste reasoning     | Repeat the exact spec inline                             |
| `add appropriate error handling` | Vague, untestable                  | `Raise \`ValidationError\` if input is None or empty`    |
| `handle edge cases`              | Which cases?                       | List each edge case explicitly as its own step           |
| `update tests`                   | What tests? Which behavior?        | `Add test for empty cart in \`tests/test_checkout.py\``  |
| `refactor as needed`             | Not a step                         | Either commit to specific refactor or remove             |

**Enforcement:** Before finalizing the plan, scan every action item for these patterns. If any are found, the plan is not ready to hand off.

## Scope Check (Run Before Writing the Plan)

Before generating action items, answer these two questions:

1. **Does this plan span multiple independent subsystems?** If yes, flag it: "This work spans N subsystems. Recommend decomposing into N sub-plans for clarity." Proceed only if the user confirms a single combined plan.
2. **Is the scope well-understood?** If blocking unknowns exist (missing spec, no schema, ambiguous acceptance criteria), group them into no more than three prioritized Open Questions before writing steps. Do not write speculative steps.

If the request is too underspecified to produce any action items even after surfacing 1-2 questions, output only the Open Questions section and a single line: "Planning blocked: resolve the above questions before a plan can be generated." Do not produce a partial plan.

## Plan Self-Review (Run After Writing the Plan)

Before handing off or presenting the plan, verify:

1. **Spec coverage** - Does every requirement in the spec/request map to at least one action item?
2. **Placeholder scan** - Re-read every action item against the No Placeholders table above.
3. **Type consistency** - Do the deliverables of step N match the inputs expected by step N+1?
4. **Validation present** - Does every slice name its check, and does a later step run the full affected suite?
5. **Vertical slices** - Does every behavior step work and pass its test on its own when it is done? Merge a step that only adds a layer into the slice that needs it.

If any check fails, fix the plan before presenting it.

## Parallel Decomposition

When generating action items, classify each step's dependency type:

- **[SEQ]**: Must wait for the previous step to complete (strict dependency).
- **[PAR]**: Can execute independently alongside other [PAR] items.

### When to Parallelize

- If 3+ items are [PAR], add a note directly after the Action Items section: "Steps [list] can run concurrently; apply `task-routing` before delegating, and add an aggregation step at the end."
- Parallelizable tasks (independent research, slices that touch separate modules) can be split. `[PAR]` says that steps may run at the same time, not that they should: `<copilot-home>/skills/task-routing/SKILL.md` decides whether to delegate.
- Sequential tasks (multi-step reasoning chains, state-dependent pipelines) MUST NOT be parallelized.

### Decomposition Rules

1. **Identify the dependency graph**: which steps produce outputs consumed by later steps?
2. **Group independent steps**: steps with no shared dependencies can run in parallel.
3. **Always include an aggregation step**: after parallel work, a single agent reviews and integrates all outputs.
4. **Separate write paths**: mark steps `[PAR]` only when they do not edit the same files.

### Example

```markdown
## Action Items

[ ] [SEQ] 1. Add the shared response type and test fixture in `src/api/models.py` (depends on: none)
[ ] [PAR] 2a. Add `GET /users/{id}` end to end with its test - AC-001; check: `pytest tests/test_users.py` (depends on: 1)
[ ] [PAR] 2b. Add `GET /products/{id}` end to end with its test - AC-002; check: `pytest tests/test_products.py` (depends on: 1)
[ ] [SEQ] 3. Verify 2a and 2b together with `pytest`, `ruff check`, and `ty check` (depends on: 2a, 2b)
```

## Outputs

One `plan.md` that follows the Plan Template, with open questions and assumptions.

## Definition of Done

- [ ] Plan Self-Review passed
- [ ] Open questions limited to 3 or fewer blocking items
- [ ] Plan reviewed and approved by requester

## Constraints

- **Technical Constraints:** Do not implement code in this step; produce a plan only.
- **Scope Constraints:** Plans should be limited to the requested scope; avoid speculative features.
- **Governance Constraints:** Align plan with `project-context.md` and `SPEC.md` if present.

## Common Pitfalls

- **Over-planning**: 30 steps where 6-10 suffice. Details emerge during execution.
- **Horizontal plans**: finishing one layer at a time hides integration faults until the last step. Plan slices instead.
- **Planning without reading**: check the existing code and docs first, or the plan repeats or contradicts them.

## References

Load these to calibrate plan structure and output format:

### Templates & Scripts

The inline Plan Template in this document is authoritative. [templates/plan-template.md](templates/plan-template.md) is the reusable output template; if they differ, follow the inline template.

- [Format Checklist Script](scripts/format_checklist.py) - Script to validate and format plan checklists.
- [Plan Output Template](templates/plan-template.md) - Copy-ready atomic implementation plan structure.

### Reference Documents

- [plan_template.md](./references/plan_template.md) - How to cut a request into vertical slices. Load when the split is not obvious.
- [feature-plan.md](./references/feature-plan.md) - Worked feature plan example. Load when unsure of appropriate granularity or when the user needs a concrete example to validate the plan structure.

<!-- output-template: templates/plan-template.md -->
<!-- deterministic-operation: scripts/format_checklist.py -->

### Scripts

- [format_checklist.py](./scripts/format_checklist.py) - Checklist formatter and validator. Converts a plain list of tasks into a structured, verb-led planning checklist with effort estimate, hygiene warnings (non-verb items, overly broad tasks), and Markdown output ready for user review.
