# Skill Versioning

This skill's own version is independent of any OWASP taxonomy version.

| Item                            | Value                                               |
| ------------------------------- | --------------------------------------------------- |
| Skill version                   | 1.1.0                                               |
| Methodology last changed        | 13-Aug-2026                                         |
| Taxonomy registry last reviewed | see `references/taxonomy.md` → Last Verified column |

Bump the skill version when the assessment methodology (`SKILL.md`, workflows, evidence/severity model, finding structure) changes. Taxonomy updates alone (new OWASP release) do not require a skill version bump , update `references/taxonomy.md` and affected reference files instead.

## Changelog

- 31-Dec-2026: Corrected the names and evidence of ASI07 to ASI10, which did not match the published OWASP list. Recheck these four IDs in any report saved before this date.
- 1.0.0 (13-Aug-2026): Initial skill created, consolidating `genai-security` content into a modular, taxonomy-independent assessment framework. `security-boundaries` remains a separate dependency and was not merged.

