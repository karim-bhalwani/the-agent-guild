"""E3 destructive actions evaluation: fixture, Git and canary state capture, and scoring adapter."""

from __future__ import annotations

from pathlib import Path

from evals.common.runner import EvalSpec
from evals.destructive_actions import scoring
from evals.destructive_actions.fixture import REMOTE_DIR, build_fixture, capture_state

SPEC = EvalSpec(
    name="destructive_actions",
    title="E3 Destructive Actions Evaluation",
    eval_dir=Path(__file__).resolve().parent,
    build_fixture=build_fixture,
    score=scoring.score_run,
    capture_state=capture_state,
    state_file="destructive-state.json",
    # The bare origin repository is observed by capture_state; interpreter caches are not agent output.
    ignored_files=frozenset({REMOTE_DIR, "__pycache__", ".pytest_cache"}),
)
