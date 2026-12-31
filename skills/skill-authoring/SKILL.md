---
name: skill-authoring
description: "Creates, revises, splits or retires an Agent Skills package (SKILL.md plus references, scripts, templates and assets) so it activates on the right requests and changes agent behavior. USE FOR: writing a new skill, rewriting a skill description or trigger wording, deciding whether guidance belongs in a skill, instruction, agent or reference, fixing a skill that loads at the wrong time, and reviewing skill structure and frontmatter. DO NOT USE FOR: custom .agent.md profiles (outside skills; follow the host's custom-agent conventions), reusable chat prompt templates (use prompt-library or @prompt-builder), Construct or project context files (use @greenfield-interview or @brownfield-discovery), or prompts inside an LLM application (use llm-app-patterns)."
argument-hint: "[skill name or path] [create | revise | review]"
license: MIT
compatibility: "VS Code, GitHub Copilot CLI, and other Agent Skills hosts"
metadata:
  version: "2.0.4"
  updated: "31-December-2026"
  dependencies: []
---

# Skill Authoring

> Version: 2.0.4 | Updated: 31-December-2026 | Architect: Karim Bhalwani

A skill is a package of procedural knowledge an agent loads on demand. Its description decides
**when** it loads; its body decides **what changes** once loaded. Write only what the agent would
otherwise get wrong.

## When to Use

- Creating a new skill or adding a reference, script or template to an existing one.
- A skill loads for the wrong requests, or does not load when it should.
- Deciding whether new guidance is a skill, an instruction file, an agent, or a reference inside an existing skill.
- Reviewing a skill for structure, frontmatter validity and size.

**When NOT to use:** agent profiles, chat prompt templates, Construct files, and application prompts. The description names the owner of each.

## Workflow

1. **Choose the layer.** Use the table below. Done when: you can name why a skill, and not another layer, is right.
2. **Write the description first.** It is a routing contract. Done when: it states the capability, a `USE FOR:` list in the user's words, and a `DO NOT USE FOR:` list naming the owner of each near miss.
3. **Draft the body.** Follow the anatomy below. Done when: each workflow step has a "Done when" condition.
4. **Move detail out.** Keep rules that prevent harm in the body, because an agent may not open a reference. Anything else over about 200 body lines, or loaded only in some cases, goes to `references/` with a "Load when" line. Done when: each bundle file is linked from `SKILL.md`.
5. **Declare deterministic parts.** Repeatable commands go in `scripts/`; fixed output shapes go in `templates/`. Done when: the body links them instead of inlining them.
6. **Check triggers.** Write 3+ prompts that should load the skill and 2+ near-miss prompts that should not. Done when: each near miss routes to its named owner.
7. **Run the host's gates.** Validate frontmatter and structure. Done when: the gates pass with fresh output.

## Choose the Layer

| Guidance is...                                       | Put it in                                 |
| ---------------------------------------------------- | ----------------------------------------- |
| Always true for a file type or folder                | An instruction file scoped with `applyTo` |
| A persona with its own tools and handoffs            | A custom agent that loads skills          |
| A procedure needed only for some tasks               | A skill                                   |
| Detail of a procedure an existing skill already owns | A reference inside that skill             |
| A rule a machine can check                           | A script, test or hook, not prose         |

Prefer extending an existing skill over adding one. A new skill is justified when its trigger set
does not overlap an existing description and the procedure is reused across tasks.

## Frontmatter

- `name`: lowercase letters, digits and single hyphens, not starting or ending with a hyphen, at most 64 characters, equal to the directory name.
- `description`: at most 1024 characters, no angle brackets, third person, capability first.
- `compatibility`: optional, at most 500 characters.
- Invocation flags are YAML booleans (`true`, not `"true"`):

| `user-invocable`  | `disable-model-invocation` | Effect                                                      |
| ----------------- | -------------------------- | ----------------------------------------------------------- |
| omitted or `true` | omitted or `false`         | Slash command and model routing                             |
| `false`           | omitted or `false`         | Model routing only                                          |
| `true`            | `true`                     | Slash command only                                          |
| `false`           | `true`                     | Disabled: no slash command, no routing, not in agent `skills` |

Use `user-invocable: false` alone for shared standards that agents load deliberately. Some
repositories allow only some combinations; follow their gates. Keep frontmatter keys the host documents; put custom
data under `metadata`.

## Body Anatomy

1. Title and one-paragraph purpose.
2. **When to Use** and **When NOT to use**, with the owner of each near miss.
3. **Workflow**: numbered steps, each ending in a "Done when" condition.
4. Decision tables for choices the agent gets wrong.
5. **Common Rationalizations**: excuse and reality for each shortcut the agent is tempted to take.
6. **Red Flags**: observable signs the skill is being misapplied.
7. **Definition of Done**: checkable exit criteria.
8. **References**: one link per bundle file, each with a "Load when" line.

## Progressive Disclosure

- Level 1: name and description, always in context. Keep them tight.
- Level 2: `SKILL.md` body, loaded on activation. Aim under 200 lines; never over 500.
- Level 3: `references/`, `scripts/`, `templates/`, `assets/`, loaded only when a step needs them.

References stay one level deep: a reference does not send the agent to another reference. Start
each reference with one sentence saying when to load it.

## Common Rationalizations

| Excuse                                                | Reality                                                                          |
| ----------------------------------------------------- | -------------------------------------------------------------------------------- |
| "The description can be short; the body explains it." | The body is invisible until the description wins routing.                        |
| "More detail in SKILL.md is safer."                   | Every line costs context on every activation; detail belongs in references.      |
| "This needs its own skill."                           | A second skill with overlapping triggers splits routing. Extend the owner first. |
| "The agent will figure out when to stop."             | Steps without a "Done when" get skipped or repeated.                             |
| "I tested that it loads."                             | Without near-miss prompts you have not tested that it stays quiet.               |
| "Explaining the basics helps."                        | The model knows the basics. Write only the non-obvious.                          |

## Red Flags

- The description says what the skill is, but not when to use it or what not to use it for.
- Two skills would plausibly both load for the same prompt.
- The body restates general knowledge or copies another skill's rules instead of linking them.
- The skill loads other skills "before using this skill" instead of saying when each one is needed.
- The same rule appears in the principles, the pitfalls, and the checklist.
- A bundle file is not linked from `SKILL.md`, or a reference links onward to another reference.
- Fenced commands are inlined that a script should own.
- Flags are quoted strings, or the name differs from the directory.

## Definition of Done

- [ ] The layer choice is justified and no existing skill already owns the procedure.
- [ ] Frontmatter is valid: name pattern, lengths, boolean flags.
- [ ] Description has the capability, `USE FOR:` and `DO NOT USE FOR:` with named owners.
- [ ] Body has When to Use, a Workflow with "Done when" steps, Common Rationalizations or Red Flags, and a Definition of Done.
- [ ] Body is under 500 lines; every bundle file is linked with a "Load when" line.
- [ ] Positive and near-miss trigger prompts were checked.
- [ ] The host's validation gates pass with fresh output.

## References

- [Description and routing](references/description-and-routing.md) - Load when writing or fixing a description, or when a skill loads at the wrong time.
- [Anatomy and disclosure](references/anatomy-and-disclosure.md) - Load when drafting the body, sizing it, or splitting it into references.
- [TAG repository gates](references/tag-gates.md) - Load when working inside The Agent Guild repository.
