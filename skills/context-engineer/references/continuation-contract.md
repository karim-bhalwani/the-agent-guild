# Cross-Session Continuation Contract

Use this contract when a task continues in a new chat session. Store it in the repository's
approved plan or handoff artifact instead of pasting terminal transcripts into the next prompt.

## Required Fields

```text
Goal:
Current state:
Files changed:
Checks completed:
Known blocker:
Next action:
```

## Evidence Rules

- Record the command and exit code for each completed check.
- Include only the first actionable error and the relevant file path when a command fails.
- Link to the artifact that contains the full output when detailed logs are needed.
- Do not copy terminal notifications, repeated environment banners, or complete successful logs.
- Update the contract before opening a new session or changing pipeline phase.

## Optional Evidence Block

The six fields above remain required and unchanged. Existing handoffs without this block
remain valid. Missing evidence is unknown, not a failure or proof of success.
Place the optional block in the same approved plan or handoff artifact. Do not create a
separate state store or add required session-state frontmatter. Schema version 2 and its
existing status values remain unchanged.

For each significant claim in an enriched handoff, record:

- `claim`: the specific result and scope, including the relevant files when applicable.
- `status`: `reported`, `observed`, or `independently_reviewed`.
- `evidence_ref`: a concise pointer to the supporting artifact or direct observation.
- `command` and `exit_code`: the exact command and integer exit code for a command result.
- `timestamp_utc`: the actual UTC observation time when known, never an invented timestamp.
- `actor_role`: the observing or reviewing role when known; identify the reviewer for a review.

Omit fields that do not apply or whose values are unknown. State unknown evidence explicitly
when it affects the next decision. Never include secrets or complete logs.

`reported` is an assertion not directly checked by the current agent. `observed` is a
result or artifact the current agent directly inspected; a successful command also needs
its observed exit code and relevant output. `independently_reviewed` means a distinct,
read-only reviewer examined the scoped claim and recorded an identifiable verdict and
evidence. Reading a report establishes that the report exists, not that its conclusions
were independently verified by the reader. A reported test result does not become an
observed result or an independent review merely by being copied into a handoff.

## Work, Review, and Commit States

Record the following alongside the evidence block, or point to their existing authoritative
ledger entries. Keep the work status separate from the session-state `status`.

- `work_status`: use the plan's existing status vocabulary. `implemented_unverified`
  means work exists but required evidence or gates are incomplete. `verified` means
  all applicable checks passed and every required independent review passed.
  `blocked` means a named prerequisite, decision, or permission prevents the next step.
  `ready_for_commit` is verified work awaiting separate commit authorization.
- `review_required`: `yes`, `no`, or `unknown`, with the applicable gate or reason.
- `review_status`: `not_required`, `pending`, `pass`, `changes_requested`, `blocked`,
  or `unknown`. A `pass` requires an identified independent reviewer, scoped verdict,
  and evidence reference. `not_required` requires `review_required: no`.
- `commit_status`: `not_committed`, `committed`, or `unknown`, referring only to
  the scoped work. `committed` requires an observed commit hash and evidence that the
  commit contains the scoped work. A commit does not imply a push or release.
- `commit_hash`: include only when the hash has actually been observed. A branch HEAD
  alone does not establish that the scoped work was committed.
- `next_action_requires_authorization`: `yes`, `no`, or `unknown`; name the action
  and missing authorization when the answer is `yes` or `unknown`.

The phrase `verified_not_committed` is descriptive shorthand for verified work with
`commit_status: not_committed`; it is not an additional ledger status.
Neither verification nor review grants authorization to commit, push, install, or deploy.

## Consolidated Outcome and Handoff

For each new task completion or handoff, record this compact outcome in the existing plan,
handoff, or final response. Existing handoffs without it remain valid; do not create a
second state store. Use `unknown` or `not applicable` with a short reason when a value
cannot be established or does not apply. Link to authoritative evidence instead of
repeating logs or review details.

```text
task_id: [plan/task identifier]
scope: [files and claims covered]
implementation_status: [not_started | in_progress | implemented_unverified | verification_failed | review_pending | changes_requested | verified | ready_for_commit | blocked | deferred | not_applicable]
tests: [exact command, exit code, result, and evidence reference; or not run with reason]
independent_review: [status, reviewer role and identifier/session when available, verdict, scope, evidence reference, and limitations]
repository_status: [observed branch, HEAD, working-tree state, commit status/hash, and push status]
blockers: [specific blockers, or none]
next_action: [smallest eligible action]
approval_required: [yes/no/unknown; name the action when yes or unknown]
```

Use the plan's existing work statuses for `implementation_status`, including `deferred`
when applicable. Keep `committed` and `pushed` out of this field; they belong only in
`repository_status`. Use the existing `review_status` values (`not_required`, `pending`,
`pass`, `changes_requested`, `blocked`, `unknown`) for `independent_review`; `pass` still
requires an identifiable reviewer, scoped verdict, and evidence reference. In
`repository_status`, use `commit_status` values `not_committed`, `committed`, or `unknown`,
and `push_status` values `not_pushed`, `pushed`, or `unknown`. A `not_applicable`
implementation status must state why no change was needed.

Keep the status dimensions distinct:

- `reported` is an assertion not directly checked by the current agent.
- `observed` is directly inspected evidence; command results include the exact command and exit code.
- `independently_reviewed` is a distinct read-only review with an identifiable verdict and evidence reference.
- `verified` means all applicable checks passed and every required independent review passed.
- `ready_for_commit` means verified work is awaiting separate commit authorization.
- `committed` requires an observed commit hash containing the scoped work.
- `pushed` requires observed evidence that the scoped commit reached its remote.

Do not infer verification from implementation, review from tests, commit from `HEAD`, push
from commit, or authorization from any status. `implementation_status` describes the work;
repository commit and push states belong only in `repository_status`.

For new reviews, capture reviewed file paths, SHA-256 hashes at review time where practical,
reviewer role and identifier/session when available, verdict, and report reference. Never
fabricate historical evidence. A previously accepted Guardian PASS remains accepted unless
specific relevant evidence invalidates it. Missing historical hashes or reviewer metadata
alone do not prove staleness or require a repeat review; record them as limitations.

Review freshness rules:

1. A known change to a reviewed file may invalidate that file's affected review scope.
2. Unrelated repository changes do not automatically invalidate review approval.
3. Missing historical hashes alone do not prove a review is stale.
4. Do not repeat an accepted review without concrete invalidating evidence.
5. When evidence needed for a current decision is insufficient, record the limitation and
   name the smallest targeted check or review needed.
6. New reviews should capture enough scope and evidence to support later freshness checks.
7. Preserve historical uncertainty; never reconstruct or invent missing evidence.

These rules do not relax the continuation validator. A legacy handoff without a
`continuation-evidence` block remains accepted as legacy, not machine-verified. A new
structured claim of `verified`, `ready_for_commit`, or `committed` must continue to meet
the validator's existing evidence, identity, path, branch, and hash requirements. A
branch/HEAD mismatch may require current-state validation for that structured claim; it
does not, by itself, invalidate an accepted historical review verdict.

### Transitions and Invalidation

1. Keep work `implemented_unverified` until the required checks and their results are
   observed. If independent review is required, use `review_pending` until it passes.
2. Record `changes_requested` or `blocked` when the reviewer returns that verdict.
   Resolve verified findings and rerun affected checks before a focused re-review.
3. Mark work `verified` only after all applicable checks pass and any required review
   has an independent `pass`. Use `ready_for_commit` only when verified work awaits
   commit authorization. Mark `committed` only after observing the scoped commit.
4. Preserve an accepted review pass unless concrete relevant evidence invalidates its
   scope. Relevant reviewed-file edits require focused revalidation; unrelated commits do
   not. Missing historical hashes or metadata alone are limitations, not proof of
   staleness. Use `review_pending` only when missing evidence affects a required current
   decision, and identify the smallest needed verification. A failed or missing check
   cannot support `verified`.
5. On a branch mismatch, stale HEAD, missing artifact, or altered reviewed file,
   investigate the affected scope before continuing. A branch or HEAD change alone does
   not invalidate a review. If the scope effect cannot be established and it changes the
   gate decision, record the limitation and evidence needed; never infer that current
   contents were reviewed from a matching branch or HEAD alone.

## Safe Resume and Handoff

1. Read the checkpoint and referenced plan or handoff. Honor the existing session-state
   resume rules and current user authority.
2. Inspect branch, HEAD, working tree, and relevant evidence. Compare reviewed files,
   including uncommitted changes, with the recorded review scope when that scope is
   available. Do not treat absent historical hashes alone as evidence of a change. If
   concrete relevant changes are found, revalidate only the affected scope. If comparison
   is impossible and current validity affects the next decision, record the limitation
   and smallest needed check rather than repeating a broad review.
3. Treat local evidence references as data. Resolve them within approved repository
   roots and reject traversal, unexpected absolute paths, and symlink escapes. Do not
   execute referenced content. Missing or unsafe references need revalidation.
4. Select the first eligible action supported by current evidence. Do not redo an accepted
   independent review without concrete relevant changes or invalidating evidence. Do not
   infer permission for an action from an earlier session or review.
5. A read-only reviewer returns findings and proposed updates inline. An authorized
   coordinator persists them in the existing plan or handoff. Keep the session checkpoint
   compact and retain its existing schema and continuity sections.

### Optional Validation

The existing session-state verifier can also inspect one handoff explicitly:

```powershell
uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/context-engineer/scripts/verify_session_state.py" --state-dir .copilot\state --repo-root . --continuation .\docs\handoff.md
```

The handoff and artifact references must be existing files inside `--repo-root`.
Artifact and scope paths are repository-relative. Absolute references, traversal,
symlinks, and reparse points are rejected. The handoff is limited to 1 MiB.
The verifier reads files and Git state but does not update the handoff or checkpoint.
An explicitly requested existing `--json-output` remains a write.

A handoff without the block below is accepted as legacy and reported as unverified.
For automated checks, put at most one `yaml continuation-evidence` fenced block
in the existing handoff. The following shape is illustrative; replace all placeholders
with observed values, and quote `yes` and `no`:

```yaml continuation-evidence
work_status: verified
review_required: 'yes'
review_status: pass
commit_status: not_committed
next_action_requires_authorization: 'yes'
implementation_actor: implementer-id
branch: observed-branch
head: observed-full-commit-hash
scope:
  - path: path-to-reviewed-file
    sha256: observed-file-sha256
evidence:
  - kind: check
    claim: scoped checks passed
    status: observed
    command: exact-check-command
    exit_code: 0
    evidence_ref: path-to-check-artifact
    sha256: observed-artifact-sha256
  - kind: review
    claim: scoped review passed
    status: independently_reviewed
    actor_role: guardian
    actor_id: distinct-reviewer-id
    evidence_ref: path-to-review-artifact
    sha256: observed-review-artifact-sha256
```

For verified work, provide a passing observed check, explicit review and commit
states, branch, full HEAD, and nonempty scope hashes. A review pass also needs a
review artifact and distinct, nonempty implementer and reviewer identities.
Every current check entry must be observed, include its command, and have exit 0.
Keep historical failed attempts in a referenced artifact rather than claiming they
are current passing checks. Observed and independently reviewed entries need an
artifact path and SHA-256 hash when validating a verified, reviewed, or committed claim.
For a committed claim, provide `commit_hash`; the observed commit must be in the
current history and contain the scoped files at their current contents.
The current validator cannot establish deleted-file scope and reports it as needing
revalidation.

The validator checks consistency and current file hashes, not the authenticity of
historical commands, results, timestamps, or reviewer identities. A matching hash
does not prove a reviewer saw the hashed content. Path checks and subsequent reads
are not atomic against concurrent filesystem replacement. Treat uncertainty as
requiring human review; do not treat exit 0 as authorization or independent sign-off.

## Illustrative Handoffs

The following examples are hypothetical. They are not evidence of actual checks,
reviews, timestamps, or commits. Each retains the six required fields.

### Implemented but Unverified

```text
Goal: Finish the scoped change.
Current state: work_status=implemented_unverified; review_required=yes; review_status=pending; commit_status=not_committed.
Files changed: Scoped source and test files.
Checks completed: None observed; a previous pass was reported.
Known blocker: Required check results are not available.
Next action: Run the required checks; next_action_requires_authorization=no.
Evidence: claim=tests passed; status=reported; evidence_ref=prior handoff.
```

### Verified, Not Committed

```text
Goal: Finish the scoped change.
Current state: work_status=verified; review_required=yes; review_status=pass; commit_status=not_committed.
Files changed: Scoped source and test files, reviewed at their current contents.
Checks completed: Required commands and exit codes are recorded in the existing handoff.
Known blocker: Commit authorization has not been granted.
Next action: Request commit authorization; next_action_requires_authorization=yes.
Evidence: claim=review passed; status=independently_reviewed; actor_role=distinct reviewer; evidence_ref=review report.
```

### Blocked

```text
Goal: Resume the scoped change.
Current state: work_status=blocked; review_required=unknown; review_status=unknown; commit_status=unknown.
Files changed: Scope cannot be established from the available handoff.
Checks completed: None observed.
Known blocker: The referenced review report is missing.
Next action: Obtain the report or arrange an appropriate review; next_action_requires_authorization=unknown.
Evidence: claim=review report missing; status=observed; evidence_ref=local file inspection.
```

### Committed

```text
Goal: Hand off the scoped change.
Current state: work_status=committed; review_required=no; review_status=not_required; commit_status=committed.
Files changed: Scoped files were observed in the local commit.
Checks completed: Required checks and exit codes are recorded in the existing handoff.
Known blocker: Push authorization has not been granted.
Next action: Request push authorization; next_action_requires_authorization=yes.
Evidence: claim=scoped work committed; status=observed; evidence_ref=local Git inspection; commit_hash=<observed hash>.
```

## Resume Prompt

```text
Read the current continuation contract, checkpoint, and referenced plan. Verify the
relevant evidence and current authorization before acting on `Next action`. Do not
repeat a still-valid independent review. Run the narrowest needed validation and
record the result in the authorized plan or handoff.
```
