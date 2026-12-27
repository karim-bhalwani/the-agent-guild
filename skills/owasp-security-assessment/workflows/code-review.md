# Workflow: Code Review (PR / Diff Scoped)

Focus on changed or relevant code only, not the whole architecture.

## Steps

1. Scope to the diff/PR; identify which domain(s) the changed code touches (web/API, AI/agent, skill).
2. Load only the check files relevant to the changed code (e.g., a change to an auth middleware → `checks/authentication.md`, `checks/authorization.md`).
3. For each changed hunk, ask: does this introduce or remove a control from `checks/*.md`? Does it touch a trust boundary (`references/trust-boundaries.md`)?
4. Score findings per `references/severity-model.md`.
5. Report in the concise PR format below.

## Output Format (PR/code-review report)

```markdown
### Scope and Coverage

[reviewed scope and evidence; source revision or snapshot; blocked or unreviewed areas and exclusions]

### Finding

[one-line title]

### Evidence

[file:line]

### Risk

[severity + one-line why]

### Recommendation

[specific, actionable fix]
```

Repeat the finding sections for each issue. If there are no findings, say so
without omitting coverage limits. Keep this format tight; use the full finding
template (`templates/finding.md`) only when requested.

