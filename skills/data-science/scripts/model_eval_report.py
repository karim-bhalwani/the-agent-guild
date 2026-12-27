"""
model_eval_report.py
====================
Generates a structured model evaluation report for a trained scikit-learn /
XGBoost / LightGBM model. Produces agent-legible findings: what passed, what
failed, and what to fix next.

No PEP 723 header here, on purpose: `uv run` then uses the packages of your
project, which you trained the model with.

Required packages (add them to your project with `uv add`):
    pandas, numpy, scikit-learn           (always required)
    pyarrow                               (for .parquet files)
    shap                                  (optional; SHAP section degrades
                                           gracefully if missing)
    xgboost / lightgbm                    (optional; only needed if the
                                           loaded model uses them)

Usage (agent context):
    from skills.data_science.scripts.model_eval_report import generate_report

    report = generate_report(
        model=trained_pipeline,
        X_test=X_test,
        y_test=y_test,
        cv_scores=cv_scores,
        task="classification",
    )
    print(report.to_markdown())

Usage (CLI):
    uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/data-science/scripts/model_eval_report.py" `
        --x-test data/X_test.parquet \\
        --y-test data/y_test.parquet \\
        --y-pred data/y_pred.csv \\
        --y-proba data/y_proba.csv \\
        --task classification \\
        --output reports/model_eval.md

The CLI accepts predictions, not serialized model files. Use generate_report()
directly when an already-loaded, trusted model is available in Python.

Exit codes:
    0 = Report generated, model meets quality bar
    1 = Report generated, model has critical issues (see findings)
    2 = Invalid input or unable to evaluate
"""

from __future__ import annotations

import argparse
import sys
from dataclasses import dataclass, field
from enum import Enum
from pathlib import Path
from typing import Any


class Severity(str, Enum):
    CRITICAL = "CRITICAL"
    WARNING = "WARNING"
    INFO = "INFO"


@dataclass
class Finding:
    severity: Severity
    category: str
    message: str
    remediation: str


@dataclass
class EvalReport:
    task: str
    metrics: dict[str, float] = field(default_factory=dict)
    cv_summary: dict[str, float] = field(default_factory=dict)
    findings: list[Finding] = field(default_factory=list)
    feature_importance: list[tuple[str, float]] = field(default_factory=list)
    has_critical: bool = False

    def to_markdown(self) -> str:
        lines: list[str] = []
        lines.append("# Model Evaluation Report")
        lines.append("")
        lines.append(f"**Task**: {self.task}")
        lines.append("")

        lines.append("## Metrics (Test Set)")
        lines.append("")
        for name, value in self.metrics.items():
            lines.append(f"- **{name}**: {value:.4f}")
        lines.append("")

        if self.cv_summary:
            lines.append("## Cross-Validation Summary")
            lines.append("")
            for name, value in self.cv_summary.items():
                lines.append(f"- **{name}**: {value:.4f}")
            lines.append("")

        if self.feature_importance:
            lines.append("## Top Features")
            lines.append("")
            lines.append("| Feature | Importance |")
            lines.append("| ------- | ---------- |")
            for name, imp in self.feature_importance[:15]:
                lines.append(f"| {name} | {imp:.4f} |")
            lines.append("")

        lines.append("## Findings")
        lines.append("")
        if not self.findings:
            lines.append("No issues detected. Model meets the quality bar.")
        else:
            lines.append("| Severity | Category | Issue | Remediation |")
            lines.append("| -------- | -------- | ----- | ----------- |")
            for f in self.findings:
                lines.append(f"| {f.severity.value} | {f.category} | {f.message} | {f.remediation} |")
        lines.append("")

        verdict = "BLOCKED" if self.has_critical else "PASSED"
        lines.append(f"## Verdict: {verdict}")
        lines.append("")
        if self.has_critical:
            lines.append("Critical findings present. Address before promoting to production.")
        else:
            lines.append("Ready for review and handoff to ai-engineer or ops.")

        return "\n".join(lines)


def _check_overfit(cv_mean: float, test_score: float, threshold: float = 0.05) -> Finding | None:
    gap = abs(cv_mean - test_score)
    if gap > threshold:
        return Finding(
            severity=Severity.WARNING,
            category="generalization",
            message=f"CV mean ({cv_mean:.3f}) differs from test ({test_score:.3f}) by {gap:.3f}.",
            remediation=(
                "Investigate distribution shift between train and test, or "
                "leakage that inflates CV score. Re-check fold assignment."
            ),
        )
    return None


def _check_cv_stability(cv_std: float, threshold: float = 0.05) -> Finding | None:
    if cv_std > threshold:
        return Finding(
            severity=Severity.WARNING,
            category="stability",
            message=f"CV std is high ({cv_std:.3f}); model performance varies across folds.",
            remediation=(
                "Increase training data, reduce model complexity, or check for "
                "imbalanced fold composition (use stratified CV)."
            ),
        )
    return None


def _check_baseline(score: float, baseline: float, metric_name: str, min_lift: float = 0.05) -> Finding | None:
    lift = score - baseline
    if lift < min_lift:
        return Finding(
            severity=Severity.CRITICAL,
            category="baseline",
            message=(f"{metric_name}={score:.3f} barely beats dummy baseline ({baseline:.3f}); lift = {lift:.3f}."),
            remediation=(
                "Model may not be learning useful structure. Re-examine features, "
                "target definition, and EDA. A model that does not beat the baseline "
                "is not worth deploying."
            ),
        )
    return None


def generate_report(
    model: Any,
    X_test: Any,
    y_test: Any,
    cv_scores: list[float] | None = None,
    task: str = "classification",
    baseline_score: float | None = None,
) -> EvalReport:
    """
    Generate a structured evaluation report.

    Args:
        model: trained scikit-learn estimator or Pipeline
        X_test: test features (pd.DataFrame or np.ndarray)
        y_test: test target
        cv_scores: list of cross-validation scores (from cross_val_score)
        task: 'classification' or 'regression'
        baseline_score: dummy baseline score for comparison
    """
    try:
        import numpy as np  # ty:ignore[import-not-found]
    except ImportError:
        raise RuntimeError("numpy is required to generate the report")

    report = EvalReport(task=task)

    if cv_scores is not None and len(cv_scores) > 0:
        cv_arr = np.asarray(cv_scores)
        report.cv_summary = {
            "cv_mean": float(cv_arr.mean()),
            "cv_std": float(cv_arr.std()),
            "cv_min": float(cv_arr.min()),
            "cv_max": float(cv_arr.max()),
            "n_folds": int(len(cv_arr)),
        }

    if task == "classification":
        from sklearn.metrics import (  # ty:ignore[import-not-found]
            accuracy_score,
            f1_score,
            log_loss,
            precision_score,
            recall_score,
            roc_auc_score,
        )

        y_pred = model.predict(X_test)
        report.metrics["accuracy"] = float(accuracy_score(y_test, y_pred))
        report.metrics["precision"] = float(precision_score(y_test, y_pred, average="weighted", zero_division=0))
        report.metrics["recall"] = float(recall_score(y_test, y_pred, average="weighted", zero_division=0))
        report.metrics["f1_weighted"] = float(f1_score(y_test, y_pred, average="weighted", zero_division=0))

        if hasattr(model, "predict_proba"):
            try:
                y_proba = model.predict_proba(X_test)
                if y_proba.shape[1] == 2:
                    report.metrics["roc_auc"] = float(roc_auc_score(y_test, y_proba[:, 1]))
                    report.metrics["log_loss"] = float(log_loss(y_test, y_proba))
            except (ValueError, AttributeError) as exc:
                report.findings.append(
                    Finding(
                        severity=Severity.INFO,
                        category="METRICS",
                        message=(f"Skipped probability-based metrics (roc_auc/log_loss): {type(exc).__name__}: {exc}"),
                        remediation=(
                            "Ensure predict_proba returns valid probabilities aligned "
                            "to y_test labels if these metrics are required."
                        ),
                    )
                )

        primary_score = report.metrics.get("roc_auc", report.metrics.get("f1_weighted"))
        if baseline_score is not None and primary_score is not None:
            f = _check_baseline(primary_score, baseline_score, "primary metric")
            if f:
                report.findings.append(f)

    elif task == "regression":
        from sklearn.metrics import mean_absolute_error, mean_squared_error, r2_score  # ty:ignore[import-not-found]

        y_pred = model.predict(X_test)
        report.metrics["mae"] = float(mean_absolute_error(y_test, y_pred))
        report.metrics["rmse"] = float(np.sqrt(mean_squared_error(y_test, y_pred)))
        report.metrics["r2"] = float(r2_score(y_test, y_pred))

        if baseline_score is not None:
            f = _check_baseline(report.metrics["r2"], baseline_score, "R^2")
            if f:
                report.findings.append(f)
    else:
        raise ValueError(f"Unsupported task: {task}. Use 'classification' or 'regression'.")

    if report.cv_summary:
        primary_test_metric = (
            report.metrics.get("roc_auc") or report.metrics.get("f1_weighted") or report.metrics.get("r2")
        )
        if primary_test_metric is not None:
            f = _check_overfit(report.cv_summary["cv_mean"], primary_test_metric)
            if f:
                report.findings.append(f)

        f = _check_cv_stability(report.cv_summary["cv_std"])
        if f:
            report.findings.append(f)

    final_estimator = _get_final_estimator(model)
    feature_names = _get_feature_names(model, X_test)
    if hasattr(final_estimator, "feature_importances_") and feature_names is not None:
        importances = final_estimator.feature_importances_
        pairs = sorted(zip(feature_names, importances), key=lambda x: x[1], reverse=True)
        report.feature_importance = [(str(n), float(v)) for n, v in pairs]

    report.has_critical = any(f.severity == Severity.CRITICAL for f in report.findings)
    return report


def _get_final_estimator(model: Any) -> Any:
    if hasattr(model, "named_steps"):
        return list(model.named_steps.values())[-1]
    return model


def _get_feature_names(model: Any, X: Any) -> list[str] | None:
    if hasattr(model, "get_feature_names_out"):
        try:
            return list(model.get_feature_names_out())
        except Exception:
            if hasattr(X, "columns"):
                return list(X.columns)
            return None
    if hasattr(X, "columns"):
        return list(X.columns)
    return None


@dataclass(slots=True)
class _PrecomputedPredictions:
    predictions: Any

    def predict(self, _X_test: Any) -> Any:
        return self.predictions


@dataclass(slots=True)
class _PrecomputedProbabilities(_PrecomputedPredictions):
    probabilities: Any

    def predict_proba(self, _X_test: Any) -> Any:
        return self.probabilities


def _read_frame(path: Path, pandas_module: Any) -> Any:
    """Read a CSV or Parquet table without deserializing executable model objects."""
    loader = pandas_module.read_parquet if path.suffix.casefold() == ".parquet" else pandas_module.read_csv
    return loader(path)


def _read_vector(path: Path, pandas_module: Any, label: str) -> Any:
    """Read a single-column prediction or target vector."""
    frame = _read_frame(path, pandas_module)
    if frame.shape[1] != 1:
        raise ValueError(f"{label} file must contain exactly one column")
    return frame.iloc[:, 0].to_numpy()


def _read_probabilities(path: Path, pandas_module: Any) -> Any:
    """Read binary-classification probabilities as a two-column numeric array."""
    frame = _read_frame(path, pandas_module)
    if frame.shape[1] != 2:
        raise ValueError("--y-proba file must contain exactly two columns")
    return frame.to_numpy()


def _validate_prediction_rows(
    X_test: Any,
    y_test: Any,
    y_pred: Any,
    y_proba: Any | None,
) -> None:
    """Require predictions and targets to align with the test feature rows."""
    expected_rows = len(y_test)
    if len(X_test) != expected_rows or len(y_pred) != expected_rows:
        raise ValueError("--x-test, --y-test, and --y-pred must have the same number of rows")
    if y_proba is not None and len(y_proba) != expected_rows:
        raise ValueError("--y-proba must have the same number of rows as --y-test")


def main() -> int:
    parser = argparse.ArgumentParser(description="Model evaluation report generator")
    parser.add_argument("--x-test", type=Path, required=True, help="Path to X_test parquet/csv")
    parser.add_argument("--y-test", type=Path, required=True, help="Path to y_test parquet/csv")
    parser.add_argument("--y-pred", type=Path, required=True, help="Path to one-column predictions parquet/csv")
    parser.add_argument(
        "--y-proba",
        type=Path,
        default=None,
        help="Optional two-column binary classification probabilities parquet/csv",
    )
    parser.add_argument("--task", choices=["classification", "regression"], required=True)
    parser.add_argument("--baseline", type=float, default=None, help="Baseline metric for comparison")
    parser.add_argument("--output", type=Path, default=None, help="Write report markdown here")
    args = parser.parse_args()

    if args.y_proba is not None and args.task != "classification":
        print("ERROR: --y-proba is only supported for classification tasks", file=sys.stderr)
        return 2

    input_paths = [
        ("X_test", args.x_test),
        ("y_test", args.y_test),
        ("y_pred", args.y_pred),
    ]
    if args.y_proba is not None:
        input_paths.append(("y_proba", args.y_proba))
    for label, path in input_paths:
        if not path.is_file():
            print(f"ERROR: {label} file not found: {path}", file=sys.stderr)
            return 2

    try:
        import pandas as pd  # ty:ignore[import-not-found]
    except ImportError as e:
        print(f"ERROR: required dependency missing: {e}", file=sys.stderr)
        return 2

    try:
        X_test = _read_frame(args.x_test, pd)
        y_test = _read_vector(args.y_test, pd, "--y-test")
        y_pred = _read_vector(args.y_pred, pd, "--y-pred")
        y_proba = _read_probabilities(args.y_proba, pd) if args.y_proba is not None else None
        _validate_prediction_rows(X_test, y_test, y_pred, y_proba)
    except (OSError, ValueError) as exc:
        print(f"ERROR: invalid prediction input: {exc}", file=sys.stderr)
        return 2

    model: _PrecomputedPredictions
    if y_proba is None:
        model = _PrecomputedPredictions(predictions=y_pred)
    else:
        model = _PrecomputedProbabilities(predictions=y_pred, probabilities=y_proba)

    report = generate_report(
        model=model,
        X_test=X_test,
        y_test=y_test,
        task=args.task,
        baseline_score=args.baseline,
    )

    md = report.to_markdown()
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(md, encoding="utf-8")
        print(f"Report written to {args.output}")
    else:
        print(md)

    return 1 if report.has_critical else 0


if __name__ == "__main__":
    sys.exit(main())
