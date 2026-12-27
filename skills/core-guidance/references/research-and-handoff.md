# Research Framing, Evidence Handoff, and Smallest Useful View

## Purpose

Use this contract to make non-trivial discovery, research, and planning work reviewable without
adding a parallel workflow. Existing agents retain their current ownership, permissions, artifacts,
and human gates.

## Applicability

Apply this contract when a task needs investigation across multiple files, components, constraints,
or evidence sources. A trivial lookup or an explicitly scoped sub-question may use one question and
plain prose.

Do not turn this contract into extra user ceremony. Derive the research frame from approved scope
and available context. Ask the user only when a genuinely blocking decision remains.

## Research Frame

Write 2-7 descriptive current-state questions before non-trivial investigation. Select only the
categories that materially affect the task:

1. What currently owns the behavior or responsibility?
2. What is the current data flow, control flow, or lifecycle?
3. What tests, commands, or evidence define correctness?
4. What constraints, edge cases, and failure modes apply?
5. What existing patterns or extension points should be reused?
6. What external capability or version-specific behavior must be verified?
7. What remains unknown after the available evidence is inspected?

Keep research questions descriptive. Do not embed a preferred design, implementation choice, or
unverified conclusion in a question.
For bounded scopes such as a Quick Surface Scan or narrow Targeted Dig, select fewer questions
from only the categories that materially affect the confirmed scope; do not pad the frame.

## Evidence Handoff

Pass the following compact structure to the next phase:

```markdown
## Evidence Handoff

### Research Questions

- Q1: ...

### Confirmed Facts

- [Fact] | Source: [file:line, command, or URL] | Confidence: [High|Medium|Low]

### Unconfirmed Observations

- [Observation] | Source: [file:line, command, or URL] | What remains unconfirmed: [...]

### Decisions

- [Approved decision and authority], or `None; research does not make design decisions.`

### Unresolved Questions

- [Question and why it matters], or `None.`

### Validation Expectations

- [Observable check, test, command, or acceptance condition]

### Next Owner

- [Existing agent or pipeline phase] because [bounded reason]
```

Preserve exact paths, commands, identifiers, and source locations. Do not copy raw transcripts,
tool logs, secrets, or speculative reasoning into the handoff. Keep unconfirmed observations
separate from confirmed facts. Preserve uncertainty stated by the source, and do not add an
unsupported cause, frequency, or mechanism.

Research-only agents must leave `Decisions` empty. A design or planning agent may record only
decisions already approved by the user or an authoritative artifact.

## Smallest Useful View

Use prose by default. Add one structural view only when it materially reduces ambiguity. Most
outputs need zero or one view; use a second only when it explains a different required boundary.

| View | Use when the output must clarify |
| --- | --- |
| Pseudocode | Business logic, ranking, or an algorithm |
| Call tree | Runtime control flow or call order |
| File tree | File ownership, responsibility, or a broad refactor |
| Contract | API, event, data, schema, or type shapes |
| Component tree | UI structure, package boundaries, or important state ownership |
| Mermaid flow or sequence | Interaction, lifecycle, or data movement between components |
| Focused diff | A proposed or completed change to an existing shape |

Rules:

- Omit the view when prose is clearer.
- Show only evidence-backed elements relevant to the task.
- Use a focused diff only for an existing shape; show the complete target shape when most of it is new.
- Do not generate HTML artifacts under this contract.
- Do not present a proposed design as current-state evidence.

## Contract Scenarios

Use these scenarios when validating an agent contract:

| Scenario | Required behavior |
| --- | --- |
| Trivial lookup | One scoped question is allowed; no visual is required |
| Repository ownership investigation | Use 2-7 current-state questions and a shallow file tree when ownership is otherwise unclear |
| Runtime-flow investigation | Use 2-7 current-state questions and a call tree or Mermaid view when order or interaction matters |
| Source expresses uncertainty | Preserve its qualifier in the handoff; do not present the claim as confirmed or add unsupported causes, frequency, or mechanisms |
| Non-trivial planning handoff | Include all Evidence Handoff sections and preserve unresolved questions |

## Completion Conditions

- Non-trivial research uses 2-7 current-state questions.
- Findings distinguish confirmed facts, approved decisions, and unresolved questions.
- Every material fact has an exact source and confidence.
- Validation expectations are observable and usable by the next phase.
- The next owner is an existing agent or pipeline phase.
- Any visual is the smallest evidence-backed view that clarifies the result.
