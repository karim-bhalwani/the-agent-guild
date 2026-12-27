---
name: example-skill
description: "Performs one focused, reusable capability with explicit activation boundaries. USE FOR: tasks that need the example capability and its bundled deterministic operation. DO NOT USE FOR: unrelated work or tasks owned by a more specific skill (name it here)."
argument-hint: "[target or task]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0"
  updated: "28-December-2026"
  dependencies: []
---

# Example Skill

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

Replace every section with the skill's own guidance. Write only what the agent would otherwise get
wrong; delete sections that add nothing. Keep only the bundle directories the skill uses; a minimal
skill may contain only `SKILL.md`. Full guidance: the `skill-authoring` skill
(`<copilot-home>/skills/skill-authoring/SKILL.md`).

## When to Use

- A concrete request this skill owns.
- A second trigger phrased the way a user would ask.

**When NOT to use:** a near-miss request and the skill or agent that owns it.

## Workflow

1. **First step.** What to do. Done when: an observable result exists.
2. **Deterministic step.** Run [the normalizer](scripts/normalize.py) on the input. Done when: it exits 0.
3. **Report.** Fill in [the result template](templates/result.md). Done when: every section has evidence.

<!-- deterministic-operation: scripts/normalize.py -->
<!-- output-template: templates/result.md -->

## Common Rationalizations

| Excuse                                           | Reality                                           |
| ------------------------------------------------ | ------------------------------------------------- |
| "This case is too small to follow the workflow." | Small cases are where skipped steps go unnoticed. |

## Red Flags

- A step is marked done without the evidence its "Done when" names.

## Definition of Done

- [ ] The requested capability is complete.
- [ ] Deterministic steps used the declared script.
- [ ] Structured output follows the declared template.

## References

- [Authoring guidance](references/authoring-guidance.md) - Load when the workflow needs domain detail that does not fit above.
- [Example fixture](assets/example.txt) - Load when testing the normalizer by hand.
