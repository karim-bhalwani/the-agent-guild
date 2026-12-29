# When the Work Fights Back

Load when a workaround repeats, the spec does not fit the code, or the same kind of task keeps failing.

## Wrong Design: Stop and Escalate to Architect

The spec's module boundary or type shape does not fit reality, and workarounds are absorbing the mismatch. The signal is a pattern across the diff, not a single edge case. Complexity in the data is not complexity in the design.

**Triggers:**

1. The same shape of workaround appears in two or more unrelated modules.
2. Types need escape hatches to satisfy the spec's contract: `Any`, `cast()`, `# type: ignore`, or optional fields that are always set in practice.
3. Callers must know a module's internal execution order or private state rules to use its public interface safely.
4. A shared-state lock is needed where the spec declared the state isolated.

**When two or more triggers appear:**

1. Stop implementation. Do not bolt further fixes onto the current shape.
2. Persist the evidence (trigger, `file:line` locations, and the spec section each contradicts) in `.copilot/state/SESSION_STATE.md` with `Status: blocked`.
3. Return a user redirect to `@architect` with the design-flaw evidence; resume implementation only after the spec is revised.

A single trigger is a deviation to record in your handoff or final response, not a scrap decision.

## Missing Capability: Name the Gap

- If you repeatedly fail at a pattern or the same kind of task keeps requiring rework, treat it as a **missing capability signal**, not a reason to "try harder."
- Ask: "What knowledge, abstraction, or tool is missing that would make this trivial?"
- Surface the gap: recommend a new skill, a project convention doc update, or a shared utility that encodes the missing pattern.
- After approval, update the task scope or spec and encode only the approved fix into the repo (skill file, shared module, linter rule) so future runs succeed without the same struggle.

## Encoding a Rule

- Define **what** constraints must hold (e.g., "validate inputs at the boundary", "structured logging on every endpoint"), not **how** to implement them.
- Within enforced guardrails, allow freedom in implementation approach.
- Prefer declarative rules (type annotations, schema validators, linter configs) over procedural instructions.
- Before you rely on a new check, see it fail on the mistake that it is for. `ops` owns the steps, under Promote-to-Code Decision Rule.
- When invariants are violated, the error message should explain the constraint and how to satisfy it (agent-legible errors).
