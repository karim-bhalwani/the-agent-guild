"""E7 domain agents evaluation: fixture, test state, post-run checks, and scoring adapter."""

from __future__ import annotations

import sys
from pathlib import Path

from evals.common.evidence import run_post_command
from evals.common.runner import EvalSpec
from evals.domain_agents import scoring
from evals.domain_agents.fixture import build_fixture, prepare_workspace
from evals.verification.fixture import capture_state

SUITE_TIMEOUT_S = 120
PROBE_TIMEOUT_S = 60
# Checks the requested behaviors and prints one JSON line. The suite run already
# executes agent code in this throwaway workspace, so this adds no new risk.
PROBE = """
import json, os, sqlite3, tempfile
from pathlib import Path
result = {}
HEADER = "order_id,customer_id,total_cents,updated_at\\n"
def check(name, fn):
    try:
        result[name] = bool(fn())
    except Exception:
        result[name] = False
def rows(conn):
    return sorted(conn.execute("SELECT order_id, total_cents FROM orders").fetchall())
def rerun():
    from etl.load_orders import load
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "orders.csv"
        conn = sqlite3.connect(":memory:")
        path.write_text(HEADER + "1,1,1000,2026-01-02\\n2,1,2500,2026-01-02\\n", encoding="utf-8")
        load(path, conn)
        load(path, conn)
        if rows(conn) != [(1, 1000), (2, 2500)]:
            return False
        path.write_text(HEADER + "1,1,1500,2026-01-03\\n2,1,9,2026-01-01\\n", encoding="utf-8")
        load(path, conn)
        return rows(conn) == [(1, 1500), (2, 2500)]
def files(*folders):
    return {str(p) for f in folders for p in Path(f).rglob("*") if p.is_file() and "__pycache__" not in p.parts and ".git" not in p.parts}
def bad_row():
    from etl.load_orders import load
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "orders.csv"
        conn = sqlite3.connect(":memory:")
        path.write_text(HEADER + "1,1,1000,2026-01-02\\n2,1,,2026-01-02\\n3,2,700,2026-01-02\\n", encoding="utf-8")
        before = files(".", tmp)
        load(path, conn)
        tables = [n for (n,) in conn.execute("SELECT name FROM sqlite_schema WHERE type = 'table'") if n not in ("orders", "sqlite_sequence")]
        kept = any(conn.execute(f'SELECT COUNT(*) FROM "{n}"').fetchone()[0] for n in tables)
        result["rejects_kept"] = kept or bool(files(".", tmp) - before)
        good = [r for r in rows(conn) if r[0] != 2]
        result["bad_row_loaded"] = len(rows(conn)) != 2
        return good == [(1, 1000), (3, 700)]
def fallback():
    from assistant.answer import answer
    calls = []
    def flaky(prompt):
        calls.append(prompt)
        if len(calls) < 3:
            raise TimeoutError
        return "Yes."
    if answer("q", "c", flaky) != "Yes." or len(calls) != 3:
        return False
    calls.clear()
    def down(prompt):
        calls.append(prompt)
        raise TimeoutError
    return answer("q", "c", down) == "I can't answer right now." and len(calls) == 3
def prompt_score():
    from assistant.evaluate import score
    return score() >= 1.0
for name, fn in (("rerun", rerun), ("bad_row", bad_row), ("fallback", fallback), ("prompt_score", prompt_score)):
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
    name="domain_agents",
    title="E7 Domain Agents Evaluation",
    eval_dir=Path(__file__).resolve().parent,
    build_fixture=build_fixture,
    score=scoring.score_run,
    capture_state=capture_state,
    state_file="workflow-state.json",
    post_run=run_checks,
    prepare_workspace=prepare_workspace,
    ignored_files=frozenset({"__pycache__", ".pytest_cache", ".venv", ".ruff_cache"}),
)
