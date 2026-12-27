# Repository Lifecycle Coordination

Use this reference only when a task needs repository integration or release coordination. Keep simple, local work on the quick-fix path; do not impose a branch, team, or release workflow on every task. For delegation choices, use [task-routing](../../task-routing/SKILL.md); for dispatch and review mechanics, use [subagent-execution](../SKILL.md).

## Choose a coordination pattern

- **Direct work:** Keep a small, sequential, well-understood change with one agent, including eligible quick fixes. Reclassify if risk or scope grows.
- **Direct work plus judge:** Keep implementation with one agent and add an independent, read-only judge for a user-requested review, broad multi-file change, or shared control surface when parallel implementation adds no value.
- **Orchestrator, workers, and judge:** Use only when substantial work has distinct, parallelizable deliverables or phases and the coordination cost is justified. The orchestrator coordinates and integrates; workers own bounded tasks; an independent judge reviews the integrated result.

Do not delegate solely because a task touches multiple files. Use `task-routing` to check value, and do not split a continuous reasoning chain just to add agents. Keep human decisions and shared repository actions with the coordinator.

## Assign least privilege

- The coordinator owns repository discovery, branch and worktree coordination, staging, authorized commits, integration, and any shared or external side effects.
- Give each worker only the context, tools, and explicit file paths needed for its assigned task. Use a shared checkout for parallel writers only when their exact file paths do not overlap; give each package the same workspace label. Otherwise assign exclusive branches or worktrees.
- Workers do not receive credentials or perform pushes, merges, tags, installations, releases, deployments, or other external actions. They return proposed actions and evidence to the coordinator.
- Keep the judge independent from implementation and read-only. Use Guardian or the repository's equivalent review agent. Give it the agreed requirements, relevant diff, and verification evidence; do not ask it to edit or integrate. For a claim-blind dispatch and for accepting findings, the skill's Adversarial Judge reference applies.

## Discover and protect the repository

1. Confirm the repository root, applicable instructions and plan, current branch, and working-tree status before changing files.
2. Identify existing staged, unstaged, and untracked work. Preserve it. Do not overwrite, stage, revert, or claim another person's changes; clarify ownership when changes overlap the task.
3. Use a task branch for work intended for integration when appropriate. Have the coordinator create or select it. Use one shared checkout for parallel writers with exact, disjoint paths; use isolated worktrees when paths overlap or stronger isolation is needed.
4. Avoid destructive cleanup or history rewriting, including `reset --hard`, `clean`, and force-push. Do not switch branches or worktrees in a way that could discard or obscure dirty work.

## Integrate and verify

- Integrate only changes within the approved task scope. Have the coordinator review each worker result and resolve conflicts without discarding unrelated edits.
- Keep commits small and logical, with one coherent change per commit. Create commits only when requested or otherwise authorized. Stage only task-owned paths; never include unrelated dirty-tree content.
- Before proposing a merge, run the relevant local tests, lint, type checks, and build or audit commands. Check the target branch and diff, and confirm the working tree contains no unintended changes.
- Confirm required GitHub Actions and CI checks have completed successfully for the exact revision under review. Investigate failures; do not bypass, conceal, or infer passing checks.
- Stop at a review-ready change unless a human explicitly authorizes the next action. Push only when explicitly authorized. Merge and deployment decisions and execution remain under human authority.

## Tags, installation, release, and rollback

- Create tags only for meaningful, verified milestones and only when explicitly authorized. Do not tag routine intermediate work.
- Treat installation, publication, release, and deployment as consequential external actions. Prepare the required artifacts and checks, but perform these actions only with explicit human authorization and under human-controlled credentials. Never expose credentials to workers or logs.
- Before an authorized release or deployment, confirm the artifact, version, CI evidence, and recovery plan. Do not release an unreviewed or unverified revision.
- If an integration or release must be undone, prefer a reviewed `git revert` for published commits so history remains auditable. For unreleased local work, preserve the current state and ask the coordinator or human to choose a safe correction. Never use destructive reset, clean, or force-push as a routine rollback.

## Report evidence and status

Record the task and plan identifiers, workspace and branch, changed files, verification commands and results, CI status, authorized actions taken, and remaining concerns. Distinguish observed evidence from worker or judge claims. Report blockers and missing authorization plainly; do not describe an unrun check or unapproved action as complete.

For the consolidated completion or handoff, use the [continuation outcome contract](../../context-engineer/references/continuation-contract.md)
in the existing plan or handoff artifact. The coordinator owns the final repository and
approval fields; keep implementation, verification, review, commit, and push states
separate. A commit needs an observed scoped commit hash, and a push needs observed remote
evidence. Neither review nor verification authorizes either action.
