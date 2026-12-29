---
name: "Testing Standards"
description: "Red/Green/Blue test discipline and framework idioms for pytest, Pester 5, Vitest and node:test. Use when writing, editing or running tests."
applyTo: "**/test_*.py, **/*_test.py, **/conftest.py, **/tests/**/*.py, **/*.Tests.ps1, **/*.test.ts, **/*.test.tsx, **/*.test.js, **/*.test.jsx, **/*.spec.ts, **/*.spec.tsx, **/*.spec.js, **/*.spec.jsx"
version: "2.0.3"
updated: "29-December-2026"
---

# Testing Standards

Defaults for any project. If the project's test config or conventions differ, follow the project.

## Red, Green, Blue

- Trace each test to an acceptance criterion in the SPEC by putting its `AC-*` ID in the test name, docstring or marker.
- Red: write one test for one criterion and run only that test. A valid Red is an assertion failure about the expected behavior; import, collection, syntax and fixture errors are not.
- Green: add the least production code that passes the test, then run the full affected suite.
- Blue: refactor production and test code only while the suite is green, and re-run it after each meaningful change.
- If a test is wrong, fix it, return to Red and record why. Never weaken, skip, xfail or delete a test to reach Green.
- Load the `tdd-standards` skill for the full procedure and evidence format.

## Test Design

- Name tests for observable behavior (`test_ac_003_rejects_expired_token`), not implementation details.
- Arrange, Act, Assert, with one behavior per test and no branching logic inside tests.
- Assert on public outputs and side effects, never on private state.
- Keep tests deterministic: no real network, no sleeps, fixed clocks, fixed random seeds.
- Mock only at process boundaries (network, clock, filesystem, subprocess, cloud SDKs). Never mock the unit under test.

## Framework Idioms

- pytest: run `uv run python -m pytest <path> -q`, narrowest path first. Use `tmp_path`, `monkeypatch` and `@pytest.mark.parametrize`; share fixtures in `conftest.py`.
- Pester 5: put discovery-time data in `BeforeDiscovery` and run-time setup in `BeforeAll`. Assert with `Should -Be` style operators.
- Pester 5: use `$TestDrive` for filesystem state unless the repo uses another isolation pattern, and `New-PesterConfiguration` for runs; invoke native tools with `pwsh -NoProfile`.
- Vitest or Jest: co-locate `*.test.ts` (`*.test.tsx` for components) next to the source; keep `*.spec.ts` only where the project already uses it.
- node:test: prefer it for small Node libraries without a runner; use `mock` from `node:test` and `node:assert/strict`.
- UI tests: query by role and accessible name (Testing Library), not by CSS selectors or test IDs.
