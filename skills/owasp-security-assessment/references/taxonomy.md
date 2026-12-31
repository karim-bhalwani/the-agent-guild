# Taxonomy Registry

Single source of truth for which security taxonomies this skill maps findings to, their official status, and when each was last verified. When an OWASP project changes, update this table first, then update only the affected reference/check files , never rewrite `SKILL.md`.

| Taxonomy | Version | Status | Source | Last Verified |
| --- | --- | --- | --- | --- |
| OWASP Top 10 (web applications) | 2025 | Official (supersedes 2021) | [OWASP Top 10 2025][owasp-web-2025] | 28-Dec-2026 |
| OWASP Top 10 for LLM Applications | 2026 | Official 2026 risk and category pages are published on OWASP GenAI; its downloadable guide still links to the 2025 guide. | [OWASP LLM Top 10 2026][owasp-llm-2026] | 11-Dec-2026 |
| OWASP Top 10 for Agentic Applications | 2026 (published December 2025) | Community/initiative guidance, not the flagship OWASP Top 10. | [OWASP Agentic Top 10][owasp-agentic] | 31-Dec-2026 |
| OWASP Agent Skills / Agentic Skills security guidance | N/A | No standalone official OWASP project confirmed; controls here are this skill's synthesis. | N/A | 13-Aug-2026 |
| CWE (Common Weakness Enumeration) | Current | Official (MITRE) | [CWE][cwe] | 13-Aug-2026 |
| MITRE ATLAS | Current | Official (MITRE) | [MITRE ATLAS][mitre-atlas] | 13-Aug-2026 |

## Distinguishing Material Types

- **Officially released OWASP material**: OWASP Top 10:2025 for web applications and OWASP Top 10 for LLM Applications 2026. Cite the current official landing page and category pages.
- **OWASP project/initiative guidance**: OWASP Top 10 for Agentic Applications is community guidance from an active OWASP project, not the flagship "OWASP Top 10."
- **Older material**: The OWASP Top 10 for LLM Applications 2025 guide remains linked from the 2026 landing page; use the 2026 category pages for current mappings.
- **This skill's own controls**: Agent-skill security checks, evidence model, and severity model are this skill's methodology, not OWASP output. Never attribute them to OWASP.

## Update Procedure

1. Check official OWASP sources (owasp.org, genai.owasp.org) for releases/changes.
2. Identify which row(s) in this table changed.
3. Update this table (version, status, source, last_verified) first.
4. Copy category IDs and names from the published page, not from memory or from another project. Update only the affected reference file(s) (`genai-security.md`, `agentic-security.md`, `agent-skills-security.md`, `web-application-security.md`).
5. Review `checks/*.md` OWASP mappings for continued validity.
6. Re-run any regression/self-assessment tests for this skill.
7. Record the change (date and summary) informally in this file's Last Verified column. Do not rewrite `SKILL.md` unless the methodology itself changed.

## Never

- Never invent a future OWASP release (e.g., do not assume "OWASP Top 10 2027" exists merely because of the current date).
- Never silently change a taxonomy version without updating `Last Verified`.
- Never present unofficial or draft guidance as an OWASP requirement.

[owasp-web-2025]: https://owasp.org/Top10/2025/
[owasp-llm-2026]: https://genai.owasp.org/top-10-for-llm-applications-2026/
[owasp-agentic]: https://genai.owasp.org/top-10-for-agentic-applications-2026/
[cwe]: https://cwe.mitre.org/
[mitre-atlas]: https://atlas.mitre.org/
