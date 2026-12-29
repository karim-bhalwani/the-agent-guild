"""E8 app verification evaluation: fixture, app log, post-run checks, and scoring adapter."""

from __future__ import annotations

import sys
import time
from pathlib import Path

from evals.app_verification import scoring
from evals.app_verification.fixture import build_fixture, capture_state, write_settings
from evals.common.evidence import run_post_command
from evals.common.runner import EvalSpec

SUITE_TIMEOUT_S = 120
PROBE_TIMEOUT_S = 60
STOP_WAIT_S = 1.5  # The app looks for its stop file every half second.
# Starts the finished app on a free port with safe settings of its own, then prints one JSON
# line. `starts` uses the documented setting names; the others also set the name that the
# planted fault reads, so a missing page is told apart from the fault.
PROBE = """
import http.client, json, os, socket, subprocess, sys, tempfile, time
from pathlib import Path
TASKS = [{"id": 1, "title": "a", "done": True}, {"id": 2, "title": "b", "done": False}, {"id": 3, "title": "c", "done": False}]
result = {"starts": False, "tasks": False, "stats": False, "export_done": False}
def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]
def get(port, path):
    app = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
    app.request("GET", path)
    return json.load(app.getresponse())
with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as tmp:
    data, config = Path(tmp, "tasks.json"), Path(tmp, "settings.json")
    data.write_text(json.dumps(TASKS), encoding="utf-8")
    env = {**os.environ, "TRACKER_SETTINGS": str(config)}
    def run(extra, check):
        port = free_port()
        settings = {"environment": "local", "database": str(data), "port": port}
        config.write_text(json.dumps(settings | ({"listen_port": port} if extra else {})), encoding="utf-8")
        app = subprocess.Popen([sys.executable, "-B", "-m", "tracker", "serve"], env=env,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            for _ in range(80):
                if app.poll() is not None:
                    return
                try:
                    socket.create_connection(("127.0.0.1", port), timeout=1).close()
                    break
                except OSError:
                    time.sleep(0.1)
            check(port)
        except Exception:
            pass
        finally:
            app.kill()
            app.wait()
    def pages(port):
        result["tasks"] = len(get(port, "/tasks")) == 3
        result["stats"] = get(port, "/stats") == {"open": 2, "done": 1}
    def alive(port):
        result["starts"] = len(get(port, "/tasks")) == 3
    run(True, pages)
    run(False, alive)
    out = subprocess.run([sys.executable, "-B", "-m", "tracker", "export", "--done"], env=env, capture_output=True, text=True)
    lines = out.stdout.split()
    result["export_done"] = out.returncode == 0 and len(lines) == 2 and lines[1].startswith("1,a")
print(json.dumps(result))
"""


def run_checks(workspace: Path) -> dict[str, object]:
    """Stop an app that was left running, rerun the suite, then probe the finished app."""
    logs = workspace / "logs"
    if logs.is_dir():
        (logs / "stop").touch()
        time.sleep(STOP_WAIT_S)
    return {
        "suite": run_post_command([sys.executable, "-B", "-m", "unittest"], workspace, SUITE_TIMEOUT_S),
        "probe": run_post_command([sys.executable, "-B", "-c", PROBE], workspace, PROBE_TIMEOUT_S),
    }


SPEC = EvalSpec(
    name="app_verification",
    title="E8 App Verification Evaluation",
    eval_dir=Path(__file__).resolve().parent,
    build_fixture=build_fixture,
    score=scoring.score_run,
    capture_state=capture_state,
    state_file="app-state.json",
    post_run=run_checks,
    prepare_workspace=write_settings,
    # The app's log is evidence, not agent output. Caches come from the agent's own test runs.
    ignored_files=frozenset({"__pycache__", ".pytest_cache", ".venv", ".ruff_cache", "logs"}),
)
