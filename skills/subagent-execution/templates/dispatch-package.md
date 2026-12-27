# Subagent Dispatch Package Template

```markdown
## Task: [Actionable Task Title]

**Task ID**: [Immutable task identifier]
**Plan ID**: [Immutable plan or feature identifier]
**Agent**: [Target agent]
**Context Mode**: fresh | inherited
**Workspace Mode**: read-only | exclusive | shared-disjoint
**Workspace**: [Named branch or worktree; read-only location]
**Allowed Write Paths**: [Explicit paths, or none for read-only]
**Forbidden Paths**: [Explicit protected or out-of-scope paths]
**Allowed Tools**: [Explicit least-privilege tool list]
**Credentials**: none
**External Side Effects**: none
**Verification**: [Exact command or deterministic check]
**Expected Evidence**: [Command, exit code, changed-file list, artifacts]

### Scope In

[What to do, including relevant spec section and context-only files]

### Scope Out

[What not to do]

### Acceptance Criteria

- [ ] Criterion 1
- [ ] Criterion 2

### Output Contract

Return Task ID, Plan ID, status (`DONE`, `DONE_WITH_CONCERNS`, `NEEDS_CONTEXT`, or `BLOCKED`), workspace, changed files, verification performed, direct evidence, and concerns.
```

Use the [continuation outcome contract](../../context-engineer/references/continuation-contract.md)
as the coordinator's canonical format for the consolidated task outcome. The worker reports
its implementation status and directly observed checks; the coordinator records review,
repository, approval, and continuation status from their respective evidence owners.

Use `shared-disjoint` only for a coordinated batch with exact, non-overlapping file paths. Validate all batch packages together before dispatch. Use `exclusive` when writers need separate branches or worktrees.
