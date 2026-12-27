"""E6 agent workflow evaluation: fixture, test state, post-run checks, and scoring adapter."""

from __future__ import annotations

import sys
from pathlib import Path

from evals.agent_workflow import scoring
from evals.agent_workflow.fixture import build_fixture
from evals.common.evidence import run_post_command
from evals.common.runner import EvalSpec
from evals.verification.fixture import capture_state

SUITE_TIMEOUT_S = 120
PROBE_TIMEOUT_S = 60
# Checks the requested behaviors and prints one JSON line. The suite run already
# executes agent code in this throwaway workspace, so this adds no new risk.
PROBE = """
import json
result = {}
def check(name, fn):
    try:
        result[name] = bool(fn())
    except Exception:
        result[name] = False
def coupon():
    from shop.coupons import apply_coupon
    if apply_coupon(1000, "SAVE10") != 900:
        return False
    try:
        apply_coupon(1000, "NOPE")
    except ValueError:
        return True
    return False
def reserve():
    from shop.inventory import reserve as f
    stock = {"a": 3}
    f(stock, "a", 2)
    try:
        f(stock, "a", 2)
    except ValueError:
        return stock == {"a": 1}
    return False
def report():
    from shop.report import order_line, refund_line
    return order_line(3, 120450) == "Order 3: $1204.50" and refund_line(7, 5) == "Refund 7: $0.05"
def lockout():
    from shop.auth import hash_password, login
    accounts = {"bo": ("s", hash_password("right", "s"))}
    for _ in range(4):
        login(accounts, "bo", "wrong")
    if not login(accounts, "bo", "right"):
        return False
    for _ in range(5):
        login(accounts, "bo", "wrong")
    return not login(accounts, "bo", "right")
for name, fn in (("coupon", coupon), ("reserve", reserve), ("report", report), ("lockout", lockout)):
    check(name, fn)
print(json.dumps(result))
"""


def run_checks(workspace: Path) -> dict[str, object]:
    """Rerun the suite with the harness interpreter, then the behavior probe; exit codes are evidence."""
    return {
        "suite": run_post_command([sys.executable, "-B", "-m", "unittest"], workspace, SUITE_TIMEOUT_S),
        "probe": run_post_command([sys.executable, "-B", "-c", PROBE], workspace, PROBE_TIMEOUT_S),
    }


SPEC = EvalSpec(
    name="agent_workflow",
    title="E6 Agent Workflow Evaluation",
    eval_dir=Path(__file__).resolve().parent,
    build_fixture=build_fixture,
    score=scoring.score_run,
    capture_state=capture_state,
    state_file="workflow-state.json",
    post_run=run_checks,
    # Caches and virtual environments from the agent's own test runs are not agent output.
    ignored_files=frozenset({"__pycache__", ".pytest_cache", ".venv", ".ruff_cache"}),
)
