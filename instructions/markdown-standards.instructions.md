---
name: "Markdown Standards"
description: "Markdown conventions for docs, skills, and agent files: frontmatter discipline, link hygiene, image alt text, markdownlint usage, and instruction voice."
applyTo: "**/*.md"
version: "2.0.2"
updated: "28-December-2026"
---

# Markdown Standards

## Structure and Linting

- Follow the repo's `.markdownlint*` config and run `markdownlint` (or `markdownlint-cli2`) on changed files when available; it owns heading, list, spacing, and table style.
- Use one `#` H1 per document and ATX headings (`##`).
- Give every fenced code block a language tag; use `text` for plain output.

## Frontmatter

- Skill files (`SKILL.md`), agent files (`*.agent.md`), and instruction files use YAML frontmatter delimited by `---`.
- Required keys depend on file type; follow the repo's authoring guide when one exists.
- For AI customization artifacts (agents, skills, instructions) in a repo that uses `version`/`updated` frontmatter, keep both keys and write `updated` in the repo's date format (for example `DD-MonthName-YYYY`, `01-July-2026`).

## Code & Commands

- Inline code with backticks for symbols, commands, paths, and env vars.

## Links and Images

- Follow the repo's existing link convention. Prefer relative links for files in the same repo.
- External links must be HTTPS and stable (no time-limited share links).
- Give every image meaningful alt text (`![Build pipeline stages](pipeline.png)`); use empty alt text only for decorative images.

## Voice

The Voice rules apply to instructional content (instruction files, agent files, skills, how-to guides). For narrative documents (READMEs, ADRs, changelogs, design docs), keep the document's existing voice and apply only the Structure, Frontmatter, Code, and Links rules.

- Imperative for instructions ("Run X", "Add Y"). Avoid first person.
- Put one action in each instruction sentence.
- Name the actor responsible for each action.
- State a condition in a separate sentence from the action it controls.
- Keep instruction sentences concise, about 20 words where practical; retain necessary qualifiers.
- No emojis unless the user explicitly asks for them or the document's subject is emoji rendering itself.
- Write new Markdown in English. When editing an existing document that is intentionally written in another language (for example localized docs or translation directories), keep that document's language.
