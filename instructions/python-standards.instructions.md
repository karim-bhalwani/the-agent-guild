---
name: "Python Coding Standards"
description: "Modern Python conventions: typing, logging, pathlib, safe subprocess and datetime use, ruff and ty checks, and uv dependency management."
applyTo: "**/*.py"
version: "2.0.2"
updated: "28-December-2026"
---

# Python Coding Standards

## Python Style

- Target the `requires-python` floor in `pyproject.toml`. Type every function signature with builtin generics (`list[str]`), `X | None`, PEP 695 `type` aliases and generics (3.12+), and `typing.override` on overriding methods.
- Use f-strings for formatting, except in logging calls: pass lazy `%s` arguments (`logger.info("loaded %s", path)`).
- Dataclasses or Pydantic for structured data models.
- `pathlib.Path` for all file operations. No `os.path` string concatenation.
- Minimal inline comments; use only for logic that cannot be immediately understood from the code or function names.
- **Use `logging` over `print`**: all library and application code must use the `logging` module. `print` is permitted only for intended user-facing CLI output and in test files.
- **Logs in services**: configure logging once at startup, write structured JSON to stdout, and include a request or trace ID. Do not log personal data, tokens or request bodies.
- **Async handlers**: do not call blocking SDKs or `time.sleep` in `async def`; use the async client or `asyncio.to_thread`.
- **Code that calls a model, embedding or vector search**: also follow [llm-apps](llm-apps.instructions.md), whatever the file is called.
- **Exception naming**: custom exceptions must end with `Error` (e.g., `ValidationError`, `PipelineError`). Never `Exception` suffix.
- **Subprocess**: pass an argument list to `subprocess.run` with `check=True`; never use `shell=True` with interpolated input.
- **Datetimes**: use timezone-aware values (`datetime.now(UTC)`); never naive `utcnow()`.
- **Linting and type checking**: run `uv run ruff check .`, `uv run ruff format <changed files>`, and `uv run ty check` after every code change. Use `ty` as the type checker; do not substitute another tool.
  - **Tool not found**: if `ruff` or `ty` is missing, ask before adding it as a dev dependency (`uv add --dev ruff ty`).
  - Fix only lint or type errors introduced by, or located in, code you changed. Report pre-existing errors in untouched code, but do not fix them unless asked.
- **Legacy code**: Apply these standards to any function or class you add or modify. Leave surrounding code in the same file untouched unless it is directly part of the change. After formatting a changed file, discard formatting-only changes outside the code directly involved in the change.
- **`minion:` comment convention**: mark a deliberately simple implementation with a known scale or correctness ceiling with a `minion:` comment naming the ceiling and upgrade path, e.g. `# minion: linear scan OK for < 500 items; switch to bisect_left if list grows`. Preserve existing `minion:` comments unless you implement the upgrade path, then remove the comment.

## Dependencies and Environment (uv)

- Use `uv` as the package manager; avoid bare `pip install` for project dependencies because it bypasses `uv.lock`.
- Prefer stable/LTS libraries. Declare lower bounds in `pyproject.toml` (`httpx>=0.28`) and commit `uv.lock` for exact versions.
- Add runtime deps with `uv add <pkg>` and dev tools with `uv add --dev <pkg>` (PEP 735 `[dependency-groups]`).
- Install with `uv sync`; use `uv sync --locked` in CI so a stale lockfile fails.
- Run code with `uv run <script>` (ensures the project environment and runs the command in it). Use `uvx <tool>` only for tools not declared in the project.
- For single-file scripts, declare dependencies with PEP 723 inline metadata (`# /// script`) and run them with `uv run script.py`.
- If `uv` fails, read the error, check `pyproject.toml` and `uv.lock`, and re-run `uv sync`. For persistent issues, delete `.venv` and run `uv sync` again.
- Never hardcode secrets; use `.env.example` (no actual values).
