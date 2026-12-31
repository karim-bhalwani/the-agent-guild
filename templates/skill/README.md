# Skill template

Use this folder to start a new skill. A skill is a set of instructions for **one** kind of
task, which Copilot loads when the task needs it.

```mermaid
flowchart LR
    C["Copy this folder<br/>to skills/name"] --> W["Write SKILL.md"]
    W --> D["Delete what you<br/>do not need"]
    D --> K["Run the checks"]
    K --> T["Try it in<br/>Copilot"]
```

This folder is not installed. Only folders under `skills/` reach users.

## Start a skill

1. **Copy** this folder to `skills/<name>/`. Use lower-case letters, digits, and single
   hyphens, 64 characters at most.
2. **Delete this README** from the copy. Installed skills have none.
3. **Set `name`** to the folder name, and rewrite `description`. Keep the words `USE FOR:`
   and `DO NOT USE FOR:`.
4. **Replace every section** of `SKILL.md`. Keep only what the agent would get wrong
   without it.
5. **Delete the folders** you do not use. The smallest skill is `SKILL.md` alone.

## What is in the folder

| File | What it is for | Delete it when |
| --- | --- | --- |
| [SKILL.md](SKILL.md) | When to use the skill, the steps, and how to know it is done | Never. It is the skill |
| [references/authoring-guidance.md](references/authoring-guidance.md) | Detail that is read only when needed | There is no extra detail |
| [scripts/normalize.py](scripts/normalize.py) | A step that code does better than a model | The skill runs no code |
| [templates/result.md](templates/result.md) | A fixed output format | The output has no fixed format |
| [assets/example.txt](assets/example.txt) | A static input file | The skill needs none |

## What the checks look for

- The description has `USE FOR` and `DO NOT USE FOR`. Only the text before
  `DO NOT USE FOR` helps to choose the skill.
- There is a section that says when the work is done, such as *Definition of Done*, and one
  about misuse, such as *Red Flags*.
- `SKILL.md` links to every file in `assets/`, `references/`, `scripts/`, and `templates/`.
- `metadata` has `version`, `updated` (DD-Month-YYYY), and `dependencies`, and skills do not
  depend on each other in a circle. `update_versions.py` sets the version and date.

Run them from the repository root:

```powershell
uv run --locked python ci\verify_skill_authoring.py --skills-dir skills --strict
uv run --locked python ci\verify_skill_routing.py
```

Then try it in Copilot: three requests that should start the skill, and two similar ones
that should not. Write down what happened. Paste the code into one request that looks easy:
an agent can answer such a request directly and skip the skill.

## Learn more

- [`skill-authoring`](../../skills/skill-authoring/SKILL.md): how to write a good skill
- [Repository checks](../../skills/skill-authoring/references/tag-gates.md): every rule
- [Architecture guide](../../docs/architecture.md#172-add-a-skill): the full recipe
