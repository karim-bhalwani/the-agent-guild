# Adversarial Judge

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

Load when dispatching an independent judge to review a plan, an implementation, or an integrated
result, or when deciding whether to accept the judge's findings.

The coordination patterns and the least-privilege rule for judges live in this skill's
`repo-lifecycle.md`. This file covers what to send the judge,
how to treat what comes back, and when to stop.

## Dispatch: Claim-Blind

Send the judge:

- **The artifact:** the plan, diff, or files under review.
- **The contract:** the spec, acceptance criteria, or approved plan it must satisfy.
- **The evidence location:** where test output, logs, or gate results can be read or re-run.

Do not send:

- The author's claim that the work is correct, finished, or tested.
- The author's reasoning, self-review, or summary of what changed.
- Hints about which findings you expect or would accept.

A judge that reads the author's claim tends to confirm it. The judge should reach its own verdict
from the artifact and the contract alone.

## Verdicts

- **"No findings" is a valid verdict.** Tell the judge so in the dispatch. A judge pressed to find
  something invents low-value findings.
- Ask for findings with severity, a cited location, and, where possible, an executable check that
  shows the problem.

## Accepting Findings

1. **Re-run every executable proof a finding cites.** A finding whose proof you cannot reproduce is
   dropped. Report the dropped count with the reason, so dropped findings stay visible.
2. **Read every cited location.** A finding whose citation does not show the claimed problem is
   dropped the same way.
3. **Rate proof strength** with Guardian's Impact Proof levels
   (`<copilot-home>/skills/guardian/references/impact-proof.md`). Prose from the judge, like prose
   from the author, proves nothing on its own.
4. Fix accepted findings, then send the updated artifact for the next round.

## Stopping

- A round **converges** when it returns no Critical, High or Medium findings.
- This is the convergence threshold for the adversarial judge and two-stage subagent review,
  not a replacement for Guardian's general intake or an applicable release gate.
- The round limit is the Pipeline Loop circuit breaker
  (`<copilot-home>/skills/context-engineer/references/pipeline-loop.md`): after 3 rounds
  without convergence, stop and surface the loop to the user. Use that single Iteration Count;
  do not keep a second counter for judge rounds.

## Degraded Review

When no independent judge is available (no separate agent, or the same agent wrote the work),
report the limitation. An optional self-review may stand in only as **degraded** review, with
the reason recorded. It never counts as independent sign-off. If independent review is required,
leave that gate blocked rather than substituting self-review.
