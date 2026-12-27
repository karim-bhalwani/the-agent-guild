# Flaky Tests

Load this reference when the same test passes and fails on the same code. A test that always fails is not flaky, whatever it is called: use the normal phases.

## 1. Measure the failure rate

- Repeat the test unchanged and record failures out of runs. Stop at about 10 failures or 100 runs. For a slow test, say how many runs you could afford.
- Run it alone, then with its suite. If it fails only in CI, copy the CI conditions: order, parallel workers, time zone, and load.
- Repeat only tests that use local or non-production resources.
- No failure in any run is not proof that the test is stable. Report the runs and conditions, and ask for the CI log.

## 2. Find the cause

Change one condition at a time and compare failure rates.

| Suspect | Experiment |
| --- | --- |
| Order or shared state | Run alone, in reverse order, and after each neighbor |
| Time | Fix the clock; try another time zone and the end of a day or month |
| Concurrency | One worker, then many; add a delay at the suspected race |
| Randomness | Fix the seed, and record the seed of a failing run |
| Outside services | Replace the service with a local fake |

The product code may be at fault, not the test. Fix the cause where it is.

## 3. Show that the fix works

Repeat under the conditions that failed. The runs you need depend on the rate you measured:

| Failure rate before | Clean runs in a row for 95% confidence |
| --- | --- |
| 20% | 14 |
| 10% | 29 |
| 5% | 59 |
| 2% | 149 |
| 1% | 299 |

For another rate, use about 3 divided by the rate. If you saw fewer than about 5 failures, the rate is uncertain, so assume a lower one. One failure means that the fix is not complete.

A retry, a longer wait, a looser assertion, or a skipped test is not a fix. Quarantine a test only if the user agrees, with an owner and a date.

Report the rate before and after, the number of runs, the cause, and the conditions.
