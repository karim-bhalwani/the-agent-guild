---
name: brainstorming
description: "Explore a fuzzy problem through dialogue before any spec exists; step 1 of brainstorming → architect → concise-planning → implementer. USE FOR: framing user problems, exploring alternatives, testing assumptions, and defining outcomes and non-goals before design. DO NOT USE FOR: writing the spec (use architect), task checklists (use concise-planning), or code (use implementer)."
argument-hint: "[idea or feature to explore]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.2"
  updated: "28-December-2026"
---

# Brainstorming Ideas Into Designs

> Version: 2.0.2 | Updated: 28-December-2026 | Architect: Karim Bhalwani

> **Pipeline position**: **explore** (1 of 4) - `brainstorming` -> `architect` -> `concise-planning` -> `implementer`. This skill produces aligned understanding and a validated design direction, NOT a formal spec, NOT a plan, NOT code.

## Mode Entry-Point Check

At the start of each session, determine the operating mode by asking: Does the user have a concrete proposal with defined components and a proposed approach?

- **Yes** → State "Entering stress-test mode" and proceed with stress-test mode rules.
- **No** → State "Entering open exploration mode" and proceed with open exploration.

If the user's input later shifts, announce the mode change explicitly (for example, "Switching to stress-test mode") and apply the new mode's rules from that point. If the proposal is partially defined, default to open exploration and stress-test only the already-decided components.

---

## Constraints

**HARD-GATE: Design-First Approval** - Before any implementation action: (1) complete the Design Self-Review (below), (2) present the design to the user, and (3) receive explicit user approval. Applies to EVERY task regardless of simplicity. No exceptions.

**DO NOT:**

- Write any code or touch implementation files
- Scaffold projects or modify implementation or source file structure; writing to `docs/plans/` is permitted
- Plan deployment strategies
- Take any implementation action before design approval

**DO:**

- Focus on design and architecture only
- Validate design incrementally with stakeholder feedback, section by section
- Explore two or three alternatives in open exploration; in stress-test mode, use at most one alternative per major decision
- Pass approved designs to `architect`

---

Help turn ideas into aligned requirements and a validated design direction through natural collaborative dialogue. The `architect` skill turns the approved design into a formal spec.

Start by understanding the current project context, then ask questions one at a time to refine the idea. Once you understand what you're building, present the design in small sections (200-300 words), checking after each section whether it looks right so far.

## The Process

### Session Rhythm

Use this rhythm within the selected mode, not as an additional intake checklist:

1. **Frame**: Identify the user problem, affected users, supporting evidence, and desired outcome before discussing a solution. Derive known facts from repository context; ask only for gaps.
2. **Diverge**: Explore two or three approaches in open exploration. In stress-test mode, walk the existing decision tree and consider at most one credible alternative per major decision.
3. **Provoke**: Challenge unsupported assumptions, solution-first framing, and feature-parity arguments. Identify the riskiest assumption by its impact on the preferred direction, not by how easy it is to test.
4. **Converge**: Recommend a direction with trade-offs, explicit non-goals, and measurable success criteria. Separate user or business outcomes from implementation outputs.
5. **Capture**: At the design review boundary, summarize the product framing using the handoff fields below. After explicit approval, pass it with the validated design to `architect`.

Keep the conversation incremental and ask one question at a time. Use a framework only when it helps resolve the current question; do not force every session through a framework or generate a long idea list.

### Understanding the idea

- Check out the current project state first (files, docs, recent commits)
- Ask questions one at a time to refine the idea
- **Lead with your recommended answer or assumption** - the user confirms or corrects, rather than thinking from scratch
- Prefer multiple choice questions when possible, but open-ended is fine too
- Only one question per message - if a topic needs more exploration, break it into multiple questions
- Focus on understanding: purpose, constraints, specific measurable outcomes that define project success
- Identify who experiences the problem and link supporting repository facts or user-provided evidence. Label unverified beliefs as assumptions; do not invent research, baselines, or targets.

### Stress-testing an existing plan

When the user has a specific plan or design to stress-test (not a fuzzy idea but a concrete proposal), switch to **stress-test mode** instead of open exploration.

**Stress-test mode rules:**

- First, list the design decisions implied by the proposal as a tree: top-level choices with their dependent sub-decisions. Present this list to the user, then resolve each node one question at a time.
- Do not generate three alternative approaches in this mode. For each major decision in the user's proposal, name at most one credible alternative and state why the user's choice is or is not preferable.
- Walk each branch of the decision tree, resolving dependencies one at a time.
- Ask **one question per message**. Never batch questions - asking multiple at once is bewildering.
- **Lead each question with your recommended answer.** The user confirms, corrects, or rejects - they never answer from scratch.
- If a question can be answered by exploring the codebase, explore the codebase instead of asking.
- Continue until every branch of the decision tree is resolved and no open questions remain.

**Completion criterion**: every decision-tree branch is resolved. State "no open design questions remain" with a summary of decisions made.

---

### Exploring approaches

- Propose two or three different approaches with trade-offs
- Present options conversationally with your recommendation and reasoning
- Lead with your recommended option and explain why

### Presenting the design

- When all clarifying questions are resolved and the user has confirmed the scope, present the design in sections
- Break it into sections of 200-300 words
- Ask after each section whether it looks right so far
- Cover: architecture, components, data flow, error handling, testing
- Be ready to go back and clarify if something doesn't make sense

## After the Design

### Design Self-Review (MANDATORY before asking user to approve)

Before presenting the finished design for user approval, run this 6-check self-review. If any check fails, fix the design before presenting:

1. **Placeholder scan** - Does the design contain `TBD`, `TODO`, `to be determined`, or `to be scoped later`? If yes, either resolve it or move it to an explicit "Open Questions" section.
2. **Internal consistency** - Do the architecture, data flow, and error handling sections agree with each other? If a component is mentioned in one section but absent in another, reconcile or explain.
3. **Scope check** - Does the design cover all requirements stated in the user request? List each requirement and confirm it is addressed.
4. **Ambiguity check** - Would a developer reading this design know exactly what to build, or would they need to ask follow-up questions? List any remaining ambiguities as explicit Open Questions.
5. **Handoff completeness** - Check that all seven handoff fields below are present. Resolve missing success-measurement inputs with the user rather than supplying invented values.
6. **Blocking assumptions** - If an assumption blocks the design decision, stop for evidence or approval of an explicit assumption; do not treat a suggested experiment as completed validation.

Only after passing all six checks: present the design to the user and wait for approval.

If the user rejects the design, ask one clarifying question to identify the specific point of disagreement, revise only the affected section, re-run the Design Self-Review for that section, and re-present. Do not restart the full design from scratch unless the user explicitly requests it.

### Documentation

- Create `docs/plans/` if it does not exist, then write the validated design to `docs/plans/YYYY-MM-DD-<topic>-design.md`
- Write clearly and concisely: short sentences, active voice, no jargon
- Before committing, confirm with the user
- If the workspace is not a git repository or the commit fails, report the exact error, leave the design document written, and continue to the handoff step without blocking

### Implementation (if continuing)

- Ask: "Ready to set up for implementation?"
- Hand off the approved design and product framing below to the `architect` skill to produce a formal specification, then to `concise-planning` for the implementation checklist

### Product Framing Handoff

Include these seven fields in the existing design document, not a separate PRD, specification, or implementation plan:

- **Problem**: State the user need, impact, and supporting evidence. Distinguish verified facts from assumptions.
- **Target users**: Name the affected user segment or role and the context in which the problem occurs.
- **Preferred direction**: State the recommendation, rationale, and relevant alternatives or stress-tested decisions.
- **Non-goals**: List adjacent capabilities explicitly excluded from this increment and why.
- **Success metrics**: Define the outcome, measurement method, and user-confirmed target and time window. Include a leading and a lagging indicator when both are useful; label unavailable baselines explicitly.
- **Riskiest assumption**: State the unproven belief most likely to invalidate the direction, its consequence if false, and available evidence.
- **Next experiment**: Propose the cheapest useful test of that assumption, with an observable result and a decision rule. If evidence already resolves it, explain why no new experiment is needed.

Propose experiments only; do not run them, scaffold prototypes, create implementation tasks, or infer approval to change code. The handoff improves Architect's inputs without changing agent ownership or approval gates.

## Key Principles

- **One question at a time, with your recommendation** - State your assumption or preferred answer first; the user confirms or redirects
- **Multiple choice preferred** - Easier to answer than open-ended when possible
- **YAGNI ruthlessly** - Remove unnecessary features from all designs
- **Explore alternatives** - Propose two or three approaches with trade-offs before settling
- **Incremental validation** - Present design in sections, validate each
- **Be flexible** - Go back and clarify when something doesn't make sense

## Outputs & Deliverables

- **Primary Output**: Design document (markdown) with architecture, components, data flow, error handling, and the seven product framing handoff fields
- **Secondary Output**: Validated design sections with stakeholder approval
- **Success Criteria**: Stakeholders agree design is buildable and complete
- **Quality Gate**: Design ready for handoff to `architect`

## Definition of Done

- [ ] Design document written to `docs/plans/` with architecture, components, and data flow
- [ ] All design sections validated incrementally with stakeholder
- [ ] 2-3 approaches explored in open exploration, or the decision tree resolved in stress-test mode
- [ ] Acceptance criteria are specific and measurable
- [ ] All seven product framing handoff fields are complete, with assumptions and unavailable baselines labeled
- [ ] Design is ready for handoff to `architect`

## Common Pitfalls

- **Leading with Solutions**: Jumping to "build a dashboard" before understanding the actual problem. Always start with "what problem are we solving?"
- **Vague Acceptance Criteria**: Ending with "sounds good" instead of specific, measurable success criteria. Define success metrics before moving forward.
- **Skipping Tradeoff Analysis**: In open exploration mode, not exploring alternatives leaves the team with one perspective. Present 2-3 approaches with trade-offs in that mode.
- **Rushing Validation**: Presenting the entire design at once instead of section-by-section validation. This leads to rework and frustration.
- **Ignoring Constraints**: Designing without understanding budget, timeline, or technical limits. Ask constraints early.
- **Assuming Shared Understanding**: "We all agree what this means" leads to misalignment. Define terms explicitly and check agreement.

## Integration Points

| Phase       | Input From             | Output To          | Context                                                                                                   |
| ----------- | ---------------------- | ------------------ | --------------------------------------------------------------------------------------------------------- |
| Exploration | User vision            | Design validation  | Ask refining questions to understand intent                                                               |
| Design      | Validated requirements | `architect`        | Pass to architect for technical specification                                                             |
| Handoff     | Approved design        | `architect`        | Provide validated design, product framing, requirements, and acceptance criteria for formal specification |
| Planning    | Design scope           | `concise-planning` | Feed into implementation planning                                                                         |

## References

Load when capturing and structuring exploration output:

### Reference Documents

- [idea_board.md](./references/idea_board.md) - Idea board template. Load when capturing multi-option exploration output - use to structure divergent ideas before converging on a preferred approach.

### Scripts

- [generate_idea_board.py](./scripts/generate_idea_board.py) - Idea board scaffolder. Run to generate a structured diverge-then-converge exploration document from a problem statement and a list of option names. Produces a scored evaluation matrix and preferred direction recommendation automatically.
