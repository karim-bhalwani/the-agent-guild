---
name: data-science
description: "Data science reference: EDA, hypothesis tests, scikit-learn/XGBoost models, forecasting, and A/B design. USE FOR: profiling data, testing hypotheses, building or interpreting models, and designing experiments. DO NOT USE FOR: ad-hoc SQL (use data-analyst), pipelines (use data-engineering), LLM apps (use llm-app-patterns), or MLOps deployment (use ops)."
argument-hint: "[analysis, model, or experiment task]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.3"
  updated: "29-December-2026"
  dependencies: []
---

# Data Science Skill

> Version: 2.0.3 | Updated: 29-December-2026 | Architect: Karim Bhalwani |

Unified reference for exploratory data analysis, statistical inference, predictive modeling, time series forecasting, and experimentation. Covers the full DS workflow: from raw dataset to validated model and reproducible artifact.

## Behavioral Directives

- **Problem before model**: never train a model before the business question, success metric, and data quality are confirmed. A 99% accurate model on the wrong question is worthless. If the user has not supplied the business question or success metric, ask for them in a single clarifying message before writing any modeling code. If the user explicitly declines or asks to proceed, state the assumed question and primary metric in a short **Assumptions** block at the top of the response and proceed with EDA.
- **EDA before modeling**: always profile distributions, missingness, and outliers before feature engineering. Skipping EDA leaks bugs into every downstream step.
- **Validation over fit**: report cross-validated metrics, never just train-set scores. Use CV mean score as the iteration signal; hold out a test set untouched until the final evaluation (evaluated exactly once, after the keep/discard loop is complete).
- **One clear approach**: recommend a single algorithm path with rationale. Present an alternative to the user only when both conditions are true: (a) the primary evaluation metric differs by less than 0.05 for metrics bounded in [0,1] (AUC-ROC, F1, PR-AUC), or by less than 5% relative for unbounded error metrics (RMSE, MAE, MASE) (this governs whether to surface an alternative model to the user; it is separate from the 0.002 tie tolerance used for iteration keep/discard decisions in the Fixed Evaluation Harness), and (b) one model is natively interpretable (linear/logistic/decision tree) while the other is not (ensemble/neural net).
- **Notebook for exploration, script for production**: use Jupyter cells for EDA and model experimentation; convert to clean `.py` modules for reproducible artifacts.

## Workflow Routing Guide

**Start here**: use the quick-reference table for the common case. Only read the numbered steps below if your situation doesn't match any table row exactly.

> **How to use the table**: match your task and target type to find the workflow. Size and interpretability only matter for predictive modeling rows.
>
> Evaluate rows from top to bottom and use the first matching row. `any` matches only when no earlier, more specific row matched.

| Task            | Target      | Size | Interpretability  | → Workflow               |
| --------------- | ----------- | ---- | ----------------- | ------------------------ |
| Explore data    | -           | any  | any               | EDA                      |
| Test hypothesis | -           | any  | any               | Statistical Testing      |
| Predict numeric | continuous  | any  | regulated         | Interpretable Regression |
| Predict numeric | continuous  | any  | any               | Regression               |
| Predict class   | binary      | any  | regulated         | Logistic or shallow tree + SHAP |
| Predict class   | binary      | any  | internal/research | XGBoost                  |
| Predict class   | multi-class | any  | any               | Multinomial              |
| Forecast        | time series | any  | any               | Time Series              |
| A/B test        | -           | any  | any               | Experiment Design        |

If no row matches, or the user's needs add a constraint:

- **Ordinal target**: ordinal or binned regression. A plain multi-class model ignores the order.
- **More than 1M rows**: develop on a sample, then scale with PySpark MLlib or Dask, or hand the ETL to `data-engineering`.
- **Regulated domain** (credit, healthcare, hiring): prefer linear or logistic models. Use a shallow tree only with SHAP explanations and a documented reason.

## EDA Workflow

The non-negotiable profiling sequence before any modeling:

1. **Shape and types**: `df.shape`, `df.dtypes`, sample 10 rows
2. **Missing data**: per-column null counts and percentages; flag columns > 30% missing
3. **Distributions**: histograms for numerics, value counts for categoricals; flag skew and rare categories
4. **Outliers**: IQR or z-score on numerics; visualize with boxplots
5. **Correlations**: pairwise correlations for numerics; flag |r| > 0.9 for multicollinearity
6. **Target leakage check**: any feature suspiciously correlated with target (|r| > 0.95) is likely leaked
7. **Class balance** (classification only): document target distribution; flag minority class below 20% as materially imbalanced and below 10% as severe. Use stratified splitting and consider class weighting (`class_weight="balanced"`); prefer PR-AUC, F1, recall, or Matthews correlation over accuracy when imbalance is material.

> If the dataset has already been split or partially processed, explicitly audit what transformations have been applied, whether split happened before or after those transformations, and whether EDA was performed on the full dataset or only the training fold. Document findings before proceeding.

> Full EDA checklist with code patterns and visualization recipes: [references/eda-reference.md](./references/eda-reference.md)

## Statistical Testing

Test selection by question type:

- **"Is mean of A different from B?"** (2 groups, numeric) → Welch's t-test (do not assume equal variance)
- **"Are groups A, B, C different?"** (3+ groups, numeric) → One-way ANOVA → Tukey HSD post-hoc
- **"Is proportion A different from B?"** (2 groups, binary) → Two-proportion z-test or chi-square
- **"Are categorical variables independent?"** (categorical x categorical) → Chi-square test of independence
- **"Non-normal distributions or small n?"** → Mann-Whitney U (2 groups), Kruskal-Wallis (3+ groups)
- **"Paired observations?"** (before/after) → Paired t-test or Wilcoxon signed-rank

Always report effect size (Cohen's d, odds ratio, eta-squared), not just p-value. Run power analysis before declaring "no significant difference."

> Full test selection tree, power analysis code, and assumption checks: [references/statistical-testing-reference.md](./references/statistical-testing-reference.md)

## Predictive Modeling

Key rules: split before feature engineering, use Pipeline objects (no leakage from scaling/imputing on full data), cross-validate on train only, evaluate on test exactly once. If test performance is more than 10% relatively worse than the CV mean, record the discrepancy and investigate it before shipping; it is not an automatic delivery block or proof of leakage. Interpret the metric's direction and scale, uncertainty, sample size, baseline, and known distribution drift; investigate leakage and apply task-specific success criteria.

> Full guide: pipeline template, algorithm selection, hyperparameter tuning, SHAP explainability, calibration, imbalanced classes: [references/modeling-reference.md](./references/modeling-reference.md)

## Time Series

Forecasting decision tree:

- **Strong seasonality + holidays + business calendar** → Prophet (`pip install prophet`)
- **Stationary, single seasonality, no exogenous** → SARIMA via statsmodels
- **Multiple related series, exogenous variables, large data** → Gradient-boosted regression on lag features (XGBoost / LightGBM)
- **Hierarchical (store-level + region-level)** → Reconcile with hts library or hierarchical Prophet

Always: decompose into trend + seasonality + residual first; check stationarity (ADF test) for ARIMA family; use time-based train/test split (NEVER random shuffle).

> Full reference: ARIMA parameter selection, Prophet tuning, residual diagnostics, forecast evaluation metrics (MAPE, sMAPE, MASE): [references/time-series-reference.md](./references/time-series-reference.md)

## Experiment Design (A/B Testing)

Pre-experiment checklist:

1. **Define primary metric**: one metric, pre-registered. Secondary metrics are descriptive only.
2. **Calculate sample size**: power analysis with realistic minimum detectable effect (MDE). Use the `validate_experiment.py` script.
3. **Define guardrails**: secondary metrics that must not regress (latency, error rate, revenue per user)
4. **Define randomization unit**: user, session, or request? Must be the same as the analysis unit.
5. **Define test duration**: minimum 1 week (capture day-of-week effects); never stop early on positive results (peeking inflates false positives)

Post-experiment validation:

- **SRM check**: chi-square test on observed vs expected traffic split. p < 0.001 means randomization is broken; results are invalid.
- **Novelty effect**: compare week 1 vs week 2 results; large drops indicate novelty effect, not real impact.
- **Heterogeneous effects**: segment by user cohort but treat as exploratory (multiple comparison problem).

> Full reference: power analysis formulas, SRM detection, sequential testing, multi-armed bandits: [references/experiment-design-reference.md](./references/experiment-design-reference.md)

## Fixed Evaluation Harness

When you iterate to improve a model, load [evaluation-harness.md](./references/evaluation-harness.md) before the first change. It holds the keep and discard rules and the ledger. These rules always apply:

- Freeze the test set, primary metric, target, evaluation script, and CV strategy. If one of them changes, earlier scores no longer compare: start a new ledger file and give the reason.
- Change one category per iteration: features, algorithm, hyperparameters, preprocessing, or data.
- Decide on the CV mean, with a default tie tolerance of 0.002. Keep a real improvement, or a tie that is simpler. Discard the rest.
- Log every iteration, including discards, with [experiment_log.py](./scripts/experiment_log.py). Never look at the test score while you iterate.
- When a model underperforms, name the class of failure before you change anything, using the Model Failure Taxonomy in [modeling-reference.md](./references/modeling-reference.md).

## Pre-Share Validation

Run the Pre-Share Validation only when producing an artifact intended for a third party (a report, chart, slide, or message the user says will be shared with stakeholders). Interactive answers to the user during analysis do not require the checklist or verdict line. Each check is answered with evidence, not assumed:

- **Denominator**: every rate and percentage states its numerator, denominator, and population; filters applied to one side are applied to both
- **Grain and duplicates**: row counts reconcile with the source after each join; no join fan-out inflates sums or counts
- **Survivorship and selection bias**: churned, deleted, filtered, or failed records are accounted for, not silently dropped
- **Simpson's paradox**: an aggregate trend is checked within the largest segments before it is claimed
- **Magnitude sanity**: totals match a known reference figure or an independent query; implausible values (negative counts, rates above 100%) are explained
- **Time window**: date boundaries, time zones, and incomplete current periods are stated
- **PII**: no personal identifiers in shared outputs; small cells (fewer than 10 records) are suppressed or aggregated
- **Correlation language**: causal wording appears only when the design supports it (randomized experiment or stated causal method)

End with one verdict line: `Ready to share`, `Ready to share with caveats: {caveats}`, or `Not ready: {blocking check}`. Never upgrade a verdict to unblock a deadline.

## Code Standards

- **Reproducibility**: set `random_state` / `random_seed` in every randomized operation
- **Type hints on production scripts**: `def train(X: pd.DataFrame, y: pd.Series) -> Pipeline:`
- **Notebook hygiene**: each notebook starts with imports + config; clear all outputs before commit (or use `nbstripout`)
- **Version data and models**: record `pd.util.hash_pandas_object(df).sum()` (or the project-standard dataset hash), model artifact path, and metric scores together

## Definition of Done

- [ ] Business question, success metric, and data inventory documented before modeling started
- [ ] EDA artifact saved (notebook or report) covering shape, missingness, distributions, correlations
- [ ] Train/test split applied BEFORE feature engineering; cross-validation on train provides validation during model selection (no separate validation holdout required)
- [ ] Cross-validation scores reported with mean and standard deviation
- [ ] Test set evaluated exactly once, after model selection
- [ ] Feature importance / SHAP summary produced for the chosen model
- [ ] Reproducibility: `random_state` set everywhere; environment captured (`requirements.txt` or `uv.lock`)
- [ ] Limitations and assumptions documented in the final report
- [ ] Pre-Share Validation verdict recorded for any finding shared outside the session
- [ ] When iterating to improve a model: every iteration (Keep AND Discard) logged to the experiment ledger via `scripts/experiment_log.py`, with change category and decision rationale

## When to Load This Skill

- Profiling a new dataset (EDA)
- Running hypothesis tests on business data
- Building classification or regression models
- Forecasting time series (sales, demand, KPIs)
- Designing or analyzing A/B experiments
- Reviewing a colleague's statistical methodology, model choices, or experiment design for correctness (not code style - use guardian for code review)

## Constraints

- Does NOT design data ingestion pipelines (use the `data-engineering` skill, handled by the `data-engineer` agent)
- Does NOT write SQL against production databases (use `data-analyst` skill)
- Does NOT serve models behind APIs or LLM agents (use `llm-app-patterns` skill or `ai-engineer` agent)
- Does NOT manage MLOps infrastructure or CI/CD (use `ops` skill)
- Does NOT skip EDA, even on a familiar dataset (data drifts; assumptions break)

## Common Traps

| Trap | Correct Approach |
| --- | --- |
| Accuracy on imbalanced classes | Use PR-AUC, F1, or class-weighted metrics |
| Several hypothesis tests without correction | Apply Bonferroni or Benjamini-Hochberg |
| One-hot encoding a high-cardinality category | Use target encoding, frequency encoding, or embeddings |
| Features that exist only after the event | Ask of each feature: would this value be known at prediction time? |
| A production model without monitoring | Define data-drift and performance-drift alerts before handoff |

## References

Load these on demand for deep-dive guidance. Read the relevant reference before writing code for that domain.

### Reference Guides

- [EDA Reference](./references/eda-reference.md) - Load when profiling data: distribution analysis, missingness, outliers, and leakage diagnostics.
- [Statistical Testing Reference](./references/statistical-testing-reference.md) - Load when testing hypotheses: test selection, power, assumptions, effect sizes, and multiple comparisons.
- [Modeling Reference](./references/modeling-reference.md) - Load when building models: algorithm selection, multiple targets, tuning, explainability, and calibration.
- [Evaluation Harness](./references/evaluation-harness.md) - Load when iterating on a model: fixed and editable surfaces, keep or discard rules, and the ledger.
- [Time Series Reference](./references/time-series-reference.md) - Load when forecasting: decomposition, model selection, evaluation, and residual diagnostics.
- [Experiment Design Reference](./references/experiment-design-reference.md) - Load when designing or analyzing experiments: power, SRM, sequential testing, and the Reporting Template.
- [Response Formats](./references/response-formats.md) - Load when reporting EDA, modeling, forecasting, or optimizer results.

### Scripts

- [validate_experiment.py](./scripts/validate_experiment.py) - SRM (Sample Ratio Mismatch) detector and minimum-sample-size calculator. Run before launching an A/B test (sample size) and before reading results (SRM).
- [model_eval_report.py](./scripts/model_eval_report.py) - generates a structured report from test predictions; its Python API can also evaluate an in-memory model and include feature importance.
- [experiment_log.py](./scripts/experiment_log.py) - append-only model iteration ledger (JSON Lines). Records every model candidate with metrics, change category, and Keep/Discard decision. Implements the fixed-harness keep/discard rules so iteration history is auditable.

<!-- deterministic-operation: scripts/validate_experiment.py -->
<!-- deterministic-operation: scripts/model_eval_report.py -->
<!-- deterministic-operation: scripts/experiment_log.py -->
