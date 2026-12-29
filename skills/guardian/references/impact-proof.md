# Impact Proof

Use Impact Proof when a small or local diff can change behavior beyond the edited lines. It extends Guardian's existing review. It does not create a separate review phase or replace severity calibration.

## Triggers

Run Impact Proof when the change affects any of these surfaces:

- Public interfaces, configuration contracts, schemas, or serialization.
- Shared mutable state, concurrency, caching, or lifecycle timing.
- External-library behavior that the implementation relies on.
- A central validation, authorization, routing, or orchestration path.
- A small diff with disproportionate downstream reach.

If none apply, record `Impact Proof: Not triggered` and continue the normal review.

## Central Safety Invariant

Choose one or two claims that, if false, would create the largest realistic blast radius. State each as a falsifiable invariant, for example:

> A read-only worker can never receive an allowed write path.

Do not attempt to prove every property. Review remaining risks through Guardian's normal findings process.

## Proof Levels

Use the strongest practical level and identify it in the report:

1. **Source citation**: the relevant contract or implementation line directly establishes the claim.
2. **Traced impossibility**: all reachable control-flow or data-flow paths establish that the unsafe state cannot occur.
3. **Executable proof**: a focused test or deterministic script exercises real code and rejects the unsafe state.
4. **Live user-surface proof**: the real user-facing workflow demonstrates the invariant end to end.

A higher number is not automatically required. Match the proof to the risk and available surface. Never claim a level that the evidence does not establish.

**Prose is not a level.** A reviewer's explanation, a docstring, a commit message, or an author's statement that the code is safe establishes nothing on its own. If the only support for an invariant is assertion, its result is `Unproven`, whatever the confidence in the argument.

**Prefer Executable proof when it is cheap.** When a short, deterministic script or focused test can call the real code path and reject the unsafe state within a few minutes, it should be run instead of stopping at levels 1-2. A level 1-2 proof is enough only when the evidence is a direct contract or exhaustive path trace, not a sampled reading. Never substitute mocks of the code under proof for the real path at level 3.

**Without a terminal, hand the proof over.** `@guardian` cannot run commands. Name the one check to run, the result that would show the invariant false, and where to save the output, under `Requested proof`. The author runs it and sends the unedited output back. Until you have read that output, the invariant stays at the level that your own evidence shows, or `Unproven`. Never report an executable proof that nobody ran.

**Name the strongest disconfirming check.** For each invariant, state the one observation that would show it false, and record whether that observation was made. A proof that never ran its disconfirming check stays at the level of evidence actually gathered.

## Proof Procedure

1. Identify behavior beyond the visible diff, including callers, consumers, persisted data, and lifecycle boundaries.
2. Select at most two Central Safety Invariants.
3. Gather the strongest practical direct evidence for each invariant.
4. Record confirmed risks as normal Guardian findings with calibrated severity.
5. Record plausible risks disproved by evidence under `Cleared Risks`.
6. Mark an invariant `Unproven` when required evidence is unavailable or disproportionately expensive. Explain the missing evidence and its consequence.

Stop when the selected invariants are proven, disproven, or explicitly marked unproven. Do not expand into an unbounded architecture audit.

## Report Shape

```markdown
### Impact Proof

**Trigger**: [contract, state, schema, lifecycle, library semantics, or disproportionate reach]

| Central Safety Invariant | Proof Level | Evidence | Result |
| ------------------------ | ----------- | -------- | ------ |
| [Falsifiable claim]      | [1-4]       | [Direct evidence] | Proven / Disproven / Unproven |

**Requested proof**: [command or test to run, the result that would disprove the invariant, and the output file, or "None"]

**Changed behavior beyond the visible diff**: [Callers, consumers, state, and lifecycle impact]

**Cleared Risks**:

- [Risk that evidence disproved, or "None"]
```

Disproven invariants must also appear in Findings. Unproven invariants affect the gate only when their realistic worst-case impact meets Guardian's existing Critical or High thresholds.
