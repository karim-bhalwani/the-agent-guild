import subprocess
import sys
from pathlib import Path


SCRIPT = Path(__file__).resolve().parents[1] / "skills" / "data-science" / "scripts" / "validate_experiment.py"


def test_proportion_sample_size_accounts_for_two_independent_arms() -> None:
    result = subprocess.run(
        [sys.executable, str(SCRIPT), "size", "--baseline", "0.10", "--mde", "0.01"],
        capture_output=True,
        text=True,
        check=True,
    )

    assert "Required n per arm: 14,745" in result.stdout
    assert "Total sample size: 29,490" in result.stdout


def test_srm_detects_significant_imbalanced_split() -> None:
    result = subprocess.run(
        [sys.executable, str(SCRIPT), "srm", "--n-control", "5165", "--n-treatment", "4835"],
        capture_output=True,
        text=True,
    )

    assert result.returncode == 1
    assert "p-value = 9.6685e-04" in result.stdout
    assert "SRM DETECTED" in result.stdout
