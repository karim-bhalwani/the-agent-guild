# TDD Evidence

**Spec:** `.copilot/specs/SPEC.md`
**Runner:** [pytest | Pester | node --test | Vitest | Jest | dotnet test | other]

## Red / Green / Blue by Acceptance Criterion

| AC     | Test                               | Red (command → failure reason)                                                    | Green (command → result)              | Blue (checks → result)      |
| ------ | ---------------------------------- | --------------------------------------------------------------------------------- | ------------------------------------- | --------------------------- |
| AC-001 | `tests/test_x.py::test_ac_001_...` | `uv run python -m pytest ...::test_ac_001_... -x` → `AssertionError: 100.00 != 113.00` | `uv run python -m pytest` → 12 passed | ruff, ty, pytest → all pass |

## Test Corrections After Red

| Test | Change | Reason |
| ---- | ------ | ------ |
| none | -      | -      |

## Exemptions

`TDD: not applicable - <reason>` (or `none`)

## Final Suite Run

- Command: `<full suite command>`
- Result: `<N passed, 0 failed, 0 skipped>`
