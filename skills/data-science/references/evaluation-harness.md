# Fixed Evaluation Harness

Load when you iterate on a model to improve it, before the first change.

When iterating to improve a model, treat the project as a hill-climbing loop with a strict separation between fixed and editable surfaces.

## The Boundary

| Surface                                   | Status                            | Examples                                                                                          |
| ----------------------------------------- | --------------------------------- | ------------------------------------------------------------------------------------------------- |
| **FIXED** (do not change while iterating) | Frozen at problem-definition time | Test set rows, primary metric definition, target definition, business question, evaluation script, CV strategy |
| **EDITABLE** (the optimization surface)   | Changes one category at a time    | Feature engineering, algorithm choice, hyperparameters, preprocessing, sampling strategy          |

If the test set or metric changes, all prior scores become incomparable. Treat the harness as immutable for the duration of the iteration loop. If the metric must change (e.g., business pivot), restart the ledger with a new file and a documented reason.

## Keep / Discard Rules

After every iteration:

| Outcome                                                       | Decision                      |
| ------------------------------------------------------------- | ----------------------------- |
| CV mean score improves beyond tie tolerance (default 0.002)   | **Keep**                      |
| CV mean score equal within tolerance AND candidate is simpler | **Keep** (simplification win) |
| CV mean score equal within tolerance, no simplification       | **Discard**                   |
| CV mean score degrades beyond tie tolerance                   | **Discard**                   |

> The held-out test set is evaluated exactly once after the keep/discard loop is complete, consistent with the Validation over fit directive.

"Simpler" means: fewer features, fewer preprocessing steps, smaller hyperparameter footprint, or removing custom code. A 0.001 drop from deleting 50 lines of preprocessing is a clear keep. A 0.001 gain from adding 50 lines is a clear discard.

## One Change Per Iteration

Every iteration changes ONE category from the editable surface:

- features (added, removed, transformed)
- algorithm (e.g., LogisticRegression -> XGBoost)
- hyperparameters
- preprocessing (encoder swap, imputation strategy)
- data (more rows, different sampling)

Multi-variable changes destroy the learning signal. If you change features AND swap the algorithm in the same iteration, you cannot tell which moved the score.

A CV strategy change modifies the fixed evaluation harness, not the editable optimization surface. Start a new ledger file with the revised harness and a documented reason; do not log it as an iteration in the existing ledger.

## Generalization Gate

Before keeping any change, ask:

> "If this exact dataset disappeared and was replaced with a refresh, would this change still be a worthwhile improvement?"

If no, the change is overfit to a quirk of the current data and should be discarded even if the score moved up. Common red flags: a feature that mirrors a single anomalous date, a hyperparameter tuned to a specific fold split, a preprocessing step that only helps because of a known data error upstream.

## The Ledger

Every iteration is logged via [scripts/experiment_log.py](../scripts/experiment_log.py) with:

- algorithm, primary metric, CV mean/std, and test score for the final selected candidate only; leave the test score unset for iteration entries and never use it to decide keep/discard
- change category (features | algorithm | hyperparameters | preprocessing | data)
- Keep / Discard decision and rationale
- description (what changed, why, what was expected)

The ledger is append-only; never edit past entries. Discarded runs stay logged because they carry signal: which features did NOT help is as valuable as which did.

**One ledger file = one fixed harness.** A ledger represents a single (test set + primary metric + target definition) tuple. If any of those change, **start a new ledger file with a new path** (e.g., `model_log_v2_pr_auc.jsonl`). The script prints a warning to stderr when a logged entry's metric does not match the most recent entry in the file. Mixing metrics or test sets in one ledger destroys the comparability that the keep/discard rules depend on.
