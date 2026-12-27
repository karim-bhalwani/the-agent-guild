# Anatomy and Disclosure

Load when drafting a skill body, sizing it, or splitting it into references.

## Package Layout

| Path          | Holds                                   | Loaded                |
| ------------- | --------------------------------------- | --------------------- |
| `SKILL.md`    | Frontmatter and the decision-level body | On activation         |
| `references/` | Detail needed only by some steps        | When a step links it  |
| `scripts/`    | Deterministic, repeatable operations    | Run, not read         |
| `templates/`  | Fixed output shapes the agent fills in  | When producing output |
| `assets/`     | Static files such as fixtures or images | When a step uses them |

Keep only the folders the skill uses. A minimal skill is a single `SKILL.md`.

## Degrees of Freedom

Match the instruction style to how fragile the task is.

| Task                                       | Style                   | Example                                              |
| ------------------------------------------ | ----------------------- | ---------------------------------------------------- |
| Many valid approaches                      | Principles and a goal   | "Prefer the smallest change that passes the test."   |
| A preferred pattern with allowed variation | Steps with defaults     | "Use the template; drop sections that do not apply." |
| One correct sequence; mistakes are costly  | A script or exact steps | "Run the migration script; do not edit SQL by hand." |

## Step Completion

Every workflow step ends with a "Done when" condition the agent can observe: a file exists, a
command exits 0, a list is empty, the user confirmed. Steps without one get skipped or repeated.

## Size Limits

- Body under 500 lines, about 5,000 tokens. Aim under 200 lines.
- Over 200 lines, move conditional detail to `references/`.
- A reference over about 100 lines starts with a short table of contents.

## Splitting Into References

Move a section out when it is needed only for some requests, is reference data (tables, schemas,
long examples), or is host- or repository-specific. Leave in `SKILL.md` anything every activation
needs: the workflow, decision tables, rationalizations, red flags and the definition of done.

Each link in `SKILL.md` carries a "Load when" line so the agent loads the file only when needed.
References are one level deep; a reference never sends the agent to another reference.

## Scripts and Templates

- Prefer a script over prose for any operation that must be exact or repeated.
- Scripts validate their inputs, print actionable errors, and exit non-zero on failure.
- Templates hold structure, not content; the agent fills them with evidence.
- Link scripts and templates from the step that uses them instead of inlining their contents.

## Portability

A skill may be installed outside the repository it was written in. Keep host-neutral guidance in
`SKILL.md`, and put repository paths, CI commands and counts in a reference whose "Load when" line
names that repository.
