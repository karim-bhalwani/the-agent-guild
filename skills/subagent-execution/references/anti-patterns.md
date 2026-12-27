# Subagent Execution Anti-Patterns

| Anti-Pattern                                          | Why                                                                   | Correct Approach                     |
| ----------------------------------------------------- | --------------------------------------------------------------------- | ------------------------------------ |
| Forwarding full session history to subagent           | Context pollution; subagent reasons about your history not their task | Compile a focused context package    |
| Skipping Stage 1 (spec compliance) to save tokens     | Reviewing quality before confirming requirements wastes review effort | Stage 1 always runs first            |
| Re-dispatching BLOCKED with only a prompt change      | BLOCKED signals structural conflict, not missing info                 | Escalate to architect                |
| Running Stage 1 and Stage 2 in the same Guardian call | Two stages serve different purposes; combined calls conflate them     | Separate dispatches                  |
| Dispatching sequential tasks in parallel              | Splits reasoning chain; errors compound                               | Respect [SEQ] / [PAR] classification |
| Assigning overlapping writers to a shared workspace   | Results race, overwrite, or include another task's changes            | Use exact disjoint file paths, or give each writer an exclusive branch or worktree |
| Granting wildcard tools, credentials, or side effects | Expands blast radius beyond the bounded task                           | List required tools; keep credentials and external effects coordinator-owned |
| Accepting an uncorrelated worker result               | Evidence or changes may belong to another task or workspace           | Match Task ID, Plan ID, workspace, files, and evidence before review |
