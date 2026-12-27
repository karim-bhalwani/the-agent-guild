# Two-Stage Review Protocol

## Stage 1: Spec Compliance Review (Did the subagent build the right thing?)

- Dispatch `guardian` with Stage 1 scope.
- Confirm the returned Task ID and Plan ID match the dispatch record.
- Confirm the returned workspace matches the assigned workspace and every changed file is within Allowed Write Paths.
- Confirm the claimed verification and evidence match the dispatch contract. Treat mismatches as an unaccepted result, not a review finding.
- Compare subagent changes against the task acceptance criteria.
- Confirm no extra files were modified and out-of-scope changes did not occur.
- Gate: If spec compliance fails, re-dispatch the subagent with the specific missing criteria.

## Stage 2: Code Quality Review (Did the subagent build it well?)

- Dispatch an independent, read-only `guardian` or equivalent reviewer for code quality.
- For this adversarial judge workflow, do not accept the result until no Critical, High, or Medium
  findings remain. Log Low findings and their accepted deferrals explicitly.
- This convergence threshold is stricter than Guardian's general intake default; it does not
  replace an applicable release gate or prevent the user from requiring a stricter threshold.
- If Guardian returns `NEEDS_CONTEXT` or `BLOCKED`, surface to the architect before proceeding.
- If quality review passes, accept output and mark task complete.

> **Why two stages?** Reviewing code quality before confirming spec compliance wastes effort. Spec first, quality second.
