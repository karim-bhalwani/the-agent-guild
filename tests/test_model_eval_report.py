import math
import importlib.util
import subprocess
import sys
from pathlib import Path
from types import ModuleType

import pytest


SCRIPT = Path(__file__).resolve().parents[1] / "skills" / "data-science" / "scripts" / "model_eval_report.py"


class _FakeSeries:
    def __init__(self, values: list[int]) -> None:
        self.values = values

    def to_numpy(self) -> list[int]:
        return self.values


class _FakeILoc:
    def __init__(self, frame: "_FakeFrame") -> None:
        self.frame = frame

    def __getitem__(self, key: tuple[slice, int]) -> _FakeSeries:
        _, column_index = key
        return _FakeSeries([row[column_index] for row in self.frame.values])


class _FakeFrame:
    def __init__(self, values: list[list[int]], columns: list[str]) -> None:
        self.values = values
        self.columns = columns
        self.shape = (len(values), len(columns))
        self.iloc = _FakeILoc(self)

    def __len__(self) -> int:
        return len(self.values)

    def to_numpy(self) -> list[list[int]]:
        return self.values


def _load_module() -> ModuleType:
    spec = importlib.util.spec_from_file_location("model_eval_report_under_test", SCRIPT)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def test_model_eval_cli_rejects_serialized_model_path() -> None:
    result = subprocess.run(
        [
            sys.executable,
            str(SCRIPT),
            "--model",
            "model.pkl",
            "--x-test",
            "X_test.csv",
            "--y-test",
            "y_test.csv",
            "--y-pred",
            "y_pred.csv",
            "--task",
            "regression",
        ],
        capture_output=True,
        text=True,
        check=False,
    )

    assert result.returncode == 2
    assert "unrecognized arguments: --model" in result.stderr


def test_model_eval_cli_help_describes_prediction_inputs() -> None:
    result = subprocess.run(
        [sys.executable, str(SCRIPT), "--help"],
        capture_output=True,
        text=True,
        check=True,
    )

    assert "--y-pred" in result.stdout
    assert "--y-proba" in result.stdout
    assert "--model" not in result.stdout


def test_precomputed_model_returns_prediction_data() -> None:
    module = _load_module()
    predictions = [0, 1]
    probabilities = [[0.9, 0.1], [0.2, 0.8]]
    model = module._PrecomputedProbabilities(predictions, probabilities)

    assert model.predict(None) == predictions
    assert model.predict_proba(None) == probabilities


def test_prediction_inputs_must_match_test_row_count() -> None:
    module = _load_module()

    with pytest.raises(ValueError, match="same number of rows"):
        module._validate_prediction_rows([1, 2], [0, 1], [0], None)


def test_model_eval_cli_generates_report_from_prediction_files(
    tmp_path: Path,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
) -> None:
    module = _load_module()
    files = {name: tmp_path / name for name in ("X_test.csv", "y_test.csv", "y_pred.csv")}
    for path in files.values():
        path.touch()
    frames = {
        "X_test.csv": _FakeFrame([[10], [20]], ["feature"]),
        "y_test.csv": _FakeFrame([[0], [1]], ["target"]),
        "y_pred.csv": _FakeFrame([[0], [1]], ["prediction"]),
    }

    pandas_module = ModuleType("pandas")
    setattr(pandas_module, "read_csv", lambda path: frames[Path(path).name])
    numpy_module = ModuleType("numpy")
    setattr(numpy_module, "sqrt", math.sqrt)
    metrics_module = ModuleType("sklearn.metrics")
    seen: dict[str, list[int]] = {}

    def mean_absolute_error(y_true: list[int], y_pred: list[int]) -> float:
        seen["y_pred"] = y_pred
        return 0.0

    setattr(metrics_module, "mean_absolute_error", mean_absolute_error)
    setattr(metrics_module, "mean_squared_error", lambda _y_true, _y_pred: 0.0)
    setattr(metrics_module, "r2_score", lambda _y_true, _y_pred: 1.0)
    sklearn_module = ModuleType("sklearn")
    setattr(sklearn_module, "metrics", metrics_module)
    monkeypatch.setitem(sys.modules, "pandas", pandas_module)
    monkeypatch.setitem(sys.modules, "numpy", numpy_module)
    monkeypatch.setitem(sys.modules, "sklearn", sklearn_module)
    monkeypatch.setitem(sys.modules, "sklearn.metrics", metrics_module)
    monkeypatch.setattr(
        sys,
        "argv",
        [
            str(SCRIPT),
            "--x-test",
            str(files["X_test.csv"]),
            "--y-test",
            str(files["y_test.csv"]),
            "--y-pred",
            str(files["y_pred.csv"]),
            "--task",
            "regression",
        ],
    )

    exit_code = module.main()

    assert exit_code == 0
    assert seen["y_pred"] == [0, 1]
    assert "# Model Evaluation Report" in capsys.readouterr().out
