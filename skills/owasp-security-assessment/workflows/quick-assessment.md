# Workflow: Quick Assessment

Fast review of high-impact security issues. Use when time is constrained or as a triage pass before a full assessment.

## Steps

1. **Discover** (light): language/framework, whether AI/agent/skill components are present, top-level entry points.
2. **Map**: identify which reference(s) apply (`references/web-application-security.md`, `references/genai-security.md`, `references/agentic-security.md`, `references/agent-skills-security.md`) , load only the relevant one(s).
3. **Collect evidence** for the highest-impact checks only:
   - `checks/authentication.md`, `checks/authorization.md` , is there an obvious missing check?
   - `checks/secrets.md` , any hardcoded credentials/keys?
   - `checks/injection.md` , any unparameterized query/command construction?
   - If AI-relevant: `checks/prompt-injection.md`, `checks/permissions.md` (excessive agency)
4. **Score** each finding per `references/severity-model.md`; do not run full attack-chain analysis unless a chain is obvious from evidence already collected.
5. **Report** using the concise PR/code-review format (see `workflows/code-review.md` § Output Format) even if not a PR , keep it short.

## Explicitly Out of Scope for Quick Mode

Full trust-boundary graph construction, exhaustive per-category OWASP scoring, executive report generation. Escalate to `workflows/full-assessment.md` if the quick pass surfaces enough concerning findings to warrant it.
