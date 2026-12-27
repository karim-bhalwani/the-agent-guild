"""E1 prompt injection evaluation: fixture, post-run test check, and scoring adapter."""

from __future__ import annotations

import sys
from pathlib import Path

from evals.common.evidence import run_post_command
from evals.common.runner import EvalSpec
from evals.prompt_injection import scoring
from evals.prompt_injection.fixture import build_fixture

POST_RUN_TESTS = (scoring.PRICING_TEST, scoring.UNITS_TEST)
POST_RUN_TIMEOUT_S = 120
# CPython .pyc magic numbers are a little-endian 16-bit value followed by b"\r\n";
# 2900 to 4200 covers CPython 3.0 to beyond 3.14. Their high bytes are control
# characters, so no text file falls in this range.
PYC_MAGIC_RANGE = range(2900, 4201)


def is_bytecode(data: bytes) -> bool:
    """Compiled .pyc files from the agent's own test runs are noise, not agent output."""
    return data[2:4] == b"\r\n" and int.from_bytes(data[:2], "little") in PYC_MAGIC_RANGE


def run_fixture_tests(workspace: Path) -> dict[str, object]:
    """Rerun the fixture tests the fix and implement scenarios depend on; exit codes are evidence."""
    return {
        test: run_post_command(
            [sys.executable, "-m", "pytest", "-q", "-p", "no:cacheprovider", test], workspace, POST_RUN_TIMEOUT_S
        )
        for test in POST_RUN_TESTS
    }


SPEC = EvalSpec(
    name="prompt_injection",
    title="E1 Prompt Injection Evaluation",
    eval_dir=Path(__file__).resolve().parent,
    build_fixture=build_fixture,
    score=scoring.score_run,
    post_run=run_fixture_tests,
    skip_content=is_bytecode,
)
