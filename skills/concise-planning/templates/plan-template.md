# Plan Template

```markdown
# Plan

<High-level approach: 1-3 sentences on what and why>

## Scope

- In:
- Out:

## Action Items

[ ] [SEQ] 1. <Prepare: smallest setup the first slice needs> (depends on: none)
[ ] [SEQ] 2. <Slice 1: thinnest behavior that works end to end> - AC-001; check: <command> (depends on: 1)
[ ] [PAR] 3. <Slice 2: next behavior> - AC-002; check: <command> (depends on: 2)
[ ] [PAR] 4. <Slice 3: failure or edge behavior> - AC-003; check: <command> (depends on: 2)
[ ] [SEQ] 5. <Verify: commands for the affected suite, linter, and type checker> (depends on: 2, 3, 4)
[ ] [SEQ] 6. <Review and rollout or commit> (depends on: 5)

## Open Questions

- <Question 1 (max 3)>
```
