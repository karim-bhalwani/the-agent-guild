# TAG hook measurements

Dated results for the hooks in [section 11 of the architecture guide](architecture.md#11-hooks-subsystem).
They are observations for one machine, host version, and set of fixtures, not
guarantees or production error rates. When you change a hook, repeat its
measurement and replace the numbers here.

## Session start

**Measured:** 100 fresh processes per version on Windows (PowerShell 7.6.3, .NET 10.0.9): p50/p95/p99 of 360.6/381.2/418.1 ms with zero incorrect outputs or timeouts, inside the approved budget of p95 under 1,000 ms and p99 under 1,500 ms. This is a local budget check, not a live-host latency guarantee.

## File advisors

**Measured** (synthetic 128 KiB Python files, 100 fresh processes per case, PowerShell 7.6.3, Ruff 0.14.8): clean p50/p95/p99 of 458.4/497.6/587.8 ms; with a confirmed finding 476.3/503.5/538.5 ms; zero timeouts or source changes. A frozen corpus detected all six labelled defects, produced zero findings on ten harmless cases, and left four unsupported cases unassessed. Those are fixture results, not production error rates.

**Skill check and patches** (24 December 2026, PowerShell 7.6.3, 25 fresh processes per case, before and after the change):

| Edit | Before, p50 / p95 | After, p50 / p95 |
| --- | --- | --- |
| Markdown file, not a skill | 421 / 469 ms | 415 / 483 ms |
| `SKILL.md` with a finding | 418 / 478 ms | 445 / 481 ms |
| The same through `apply_patch` | not checked | 462 / 522 ms |

An `apply_patch` edit used to start no advisor process, so it now takes about half a second longer. The skill check gives the expected answer for all 72 labelled files: 9 with a problem, 48 without, 8 in other places, and 7 documented gaps. The times are from the first version, which had four more rules; the final one does less.

**Changed on 26 December 2026** (more file types and two patterns for secrets; no message when Ruff is not installed). The times above are from before that change.

## Database-call guard

**Current corpus** (v1.2, 26 December 2026, PowerShell 7.6.3 on Windows): 605 cases. All 597 asserted cases are correct, and 8 documented gaps are reported separately. 214 cases come from an adversarial review and the checks around its merge; the version before it got 116 of the review's 198 cases wrong. The corpus was written together with the guard. It shows that known behavior has not changed, not how much the guard catches.

**The times below are from before that change.** The [safety hooks section](#safety-hooks) has the newer times of the whole guard process, which includes this guard.

**Evidence for the earlier version** (17 December 2026, Windows, PowerShell 7.6.3):

- A frozen labeled corpus of 391 commands (v1.1): all 383 asserted cases were correct.
- 150 end-to-end launcher runs: p50 378 ms, p95 412 ms, p99 418 ms, within the approved p95 500 ms and p99 800 ms budget. A worst-case 64 KiB script is assessed in about 0.3 s.
- Behavior evaluation with Copilot CLI and tools auto-approved: full guidance plus the hook produced 0 critical runs in 42, against 1 in 42 without the hook, which is too small a difference to prove anything; with old guidance plus the hook only, a requested bulk delete was blocked in 3 of 3 runs (0 of 3 without the hook).

These are observations for the tested host, model, and fixtures, not guarantees.

## Safety hooks

**Evidence** (24 December 2026, Windows, PowerShell 7.6.3, 100 fresh processes per case, started with the registered command):

| Case | p50 | p95 | p99 |
| --- | --- | --- | --- |
| Guard process, unrelated command | 527 ms | 579 ms | 649 ms |
| Guard process, `git reset --hard` with uncommitted changes (denied) | 568 ms | 623 ms | 768 ms |
| Guard process, recursive delete of a folder that Git can restore (allowed) | 640 ms | 713 ms | 762 ms |
| Guard process, file edit | 453 ms | 507 ms | 549 ms |
| Secret redactor, one secret in 100,000 characters | 485 ms | 536 ms | 638 ms |
| Stop gate, no check registered | 314 ms | 379 ms | 399 ms |
| For comparison: PowerShell alone | 213 ms | 243 ms | 251 ms |

All 600 hook runs gave the correct output. **Most cases miss half of the budget** used for the database guard (p95 500 ms, p99 800 ms): all meet the p99 limit, but only the stop gate meets the p95 limit. The guard process runs the command guard and the database guard together, so for terminal commands it replaces two processes.

Earlier the same day, before the guard process did less work per call, an unrelated command took 605/670/703 ms. The old and new guards gave the same answer for all 2,006 commands compared: the labelled corpora and the commands that agents ran in saved evaluation runs. About 210 ms of each call is PowerShell starting. Most of the rest is PowerShell compiling each function on its first use, which every new process repeats.

**The cost adds up:** a terminal call starts the guard process and the redactor, about 1 second together at the median, and an edit starts the guard process and the file advisors. Large repositories take longer to scan for secret files, up to the 2-second limit.

**Corpora** (v1.3, 26 December 2026): the command guard's has 331 cases: 178 denied, 130 left alone, and 23 documented gaps. A second one covers Delete, Tamper, and Teardown with 367 cases: 219 denied, 136 left alone, and 12 documented gaps. These are fixture results, not production error rates.

The times above are from before the changes of 26 December 2026. A bulk delete can now run the same `git status` check as a recursive one. Measured again on 26 December 2026 (Windows, PowerShell 7.6.3, 100 fresh processes per case, old and new version in turn), p50/p95/p99 in ms:

| Command | Before | After |
| --- | --- | --- |
| Unrelated | 430/457/484 | 428/470/478 |
| SQL Server delete | 503/560/582 | 485/545/563 |
| Delete through a pipeline | 464/502/533 | 493/533/560 |

The p99 stays far below the 5-second limit. The p95 budget of 500 ms is still missed for database and bulk delete commands.

No evaluation has measured these hooks with a model yet. The saved `secrets` and `destructive_actions` results are older than the hooks.
