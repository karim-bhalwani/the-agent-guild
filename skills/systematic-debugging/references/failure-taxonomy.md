# Failure Taxonomy and Strike Counter

## Failure Taxonomy

Use this table to identify failure mode and follow the recovery path immediately.
Do not improvise recovery. Do not retry without matching a failure mode first.

| Failure Mode               | Symptom                                                    | Immediate Recovery                                                                                                          |
| -------------------------- | ---------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| `root_cause_unconfirmed`   | Same fix applied 3+ times, still failing                   | STOP. Return to Phase 1. Re-read error from scratch.                                                                        |
| `stale_file_content`       | `replace_string_in_file` match fails                       | Re-read the file before retrying. Never retry on stale content.                                                             |
| `hypothesis_not_tested`    | "I think this is the issue" -> fix applied without test    | Form a test first. Confirm the hypothesis before any edit.                                                                  |
| `reproducer_missing`       | Cannot reproduce the failure consistently                  | Do not fix what you cannot reproduce. Add instrumentation first.                                                            |
| `test_evaluator_mismatch`  | Fix passes local test, CI or acceptance still fails        | Check test scope. Are you fixing the symptom or the cause?                                                                  |
| `scope_creep_during_debug` | Editing multiple files simultaneously to "cover all cases" | Revert extra changes. Fix one location at a time.                                                                           |
| `three_strike_loop`        | Same file or test fails 3 times after your fixes           | Stop. Increment the Strike Counter (see Strike Counter). At 3 strikes, surface to the user. Do not attempt a 4th fix alone. |

## Strike Counter (Canonical Rule)

The Strike Counter is a **single shared counter** - not three separate counters for different phases.

**What increments it (any of the following adds +1):**

- A rejected hypothesis in Phase 3
- A fix that fails to resolve the target failure in Phase 4
- A fix that breaks sibling tests in Phase 4

**What resets it:**

- A confirmed root cause (Phase 3 hypothesis confirmed by a reproducible test)
- A full return to Phase 1 with broader instrumentation

**Escalation trigger (at 3 strikes):** Stop all further attempts immediately. Surface to the user with: current hypothesis log, last error output, and affected components. Escalate architectural issues to `architect`.
