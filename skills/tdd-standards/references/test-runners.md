# Native Test Runners

Use the runner the project already uses. When a project has none, use the default listed here.
Run a single test for Red, then the full affected suite for Green and Blue.

## Python - pytest (default)

Tests live in `tests/` as `test_*.py`; test functions start with `test_`.

```python
from decimal import Decimal

from shop.checkout import cart_of, checkout_total


def test_ac_001_checkout_total_includes_ontario_tax():
    """AC-001: A $100 cart in Ontario totals $113.00 at checkout."""
    assert checkout_total(cart_of(Decimal("100.00")), province="ON") == Decimal("113.00")
```

| Step  | Command |
| ----- | ------- |
| Red   | `uv run python -m pytest tests/test_checkout.py::test_ac_001_checkout_total_includes_ontario_tax -x` |
| Green | `uv run python -m pytest tests/test_checkout.py` then `uv run python -m pytest` |
| Blue  | `uv run python -m pytest`, `uv run ruff check .`, `uv run ty check` |

- Add pytest as a dev dependency with `uv add --dev pytest` when it is missing.
- Select by criterion: `uv run python -m pytest -k ac_001`.
- Use `pytest.raises` for error criteria and `pytest.mark.parametrize` for tables of examples.
- Use fixtures for setup; keep them in `conftest.py` when shared.
- A valid Red shows `FAILED` with an `AssertionError` (or the expected `pytest.raises` failure), not `ERROR` during collection.

## PowerShell - Pester 5

Tests live next to the code or in a `tests/` folder as `*.Tests.ps1`.

| Step  | Command |
| ----- | ------- |
| Red   | `Invoke-Pester -Path tests/Checkout.Tests.ps1 -FullNameFilter '*AC-001*' -Output Detailed` |
| Green | `Invoke-Pester -Path tests -Output Detailed` |
| Blue  | `Invoke-Pester -Path tests`, `Invoke-ScriptAnalyzer -Path . -Recurse` |

- A valid Red shows `[-]` with an `Expected ... but got ...` message, not a `RuntimeException` in `BeforeAll`.

## JavaScript and TypeScript

| Runner      | Red (single test)                          | Green / Blue (suite) |
| ----------- | ------------------------------------------ | -------------------- |
| `node:test` | `node --test --test-name-pattern="AC-001"` | `node --test`        |
| Vitest      | `npx vitest run -t "AC-001"`               | `npx vitest run`     |
| Jest        | `npx jest -t "AC-001"`                     | `npx jest`           |

- A valid Red is an assertion failure (`AssertionError`, `expect(...).toBe(...)`), not a module-resolution error.

## .NET

| Step  | Command |
| ----- | ------- |
| Red   | `dotnet test --filter "FullyQualifiedName~AC_001"` |
| Green | `dotnet test` |
| Blue  | `dotnet test`, `dotnet format --verify-no-changes` |

## SQL and data pipelines

- Express data criteria as pytest tests against small, versioned fixtures (CSV or Parquet) or an in-memory engine such as DuckDB or SQLite.
- For dbt projects, use `dbt test --select <model>` for schema and data tests, and pytest for transformation logic.
- A valid Red is a failed row-count, schema, or value assertion on the fixture, not a connection error.

## Notebooks and models

- Move logic under test out of notebooks into importable modules, then test with pytest.
- For model quality criteria, assert against fixed seeds and an agreed threshold from the spec (for example, `AC-004: F1 >= 0.80 on fixtures/eval_v1.parquet`).

## Property, Differential, and Exhaustive Tests

Use the library the project already has. Adding one is a new dependency and needs the usual justification.

| Language                | Common property-testing library |
| ----------------------- | ------------------------------- |
| Python                  | Hypothesis                      |
| JavaScript / TypeScript | fast-check                      |
| .NET                    | FsCheck                         |
| PowerShell              | None in Pester; loop over inputs from a fixed seed (`Get-Random -SetSeed`) |

A property test states the rule and lets the library find a counterexample:

```python
from hypothesis import given, strategies as st

from shop.money import format_amount, parse_amount


@given(st.integers(min_value=0, max_value=10**12))
def test_ac_004_amount_survives_a_round_trip(cents):
    """AC-004: Any stored amount reads back unchanged."""
    assert parse_amount(format_amount(cents)) == cents
```

A differential test compares two implementations on the same inputs. It needs no library:

```python
@pytest.mark.parametrize("order", recorded_orders())
def test_ac_007_new_pricing_matches_the_old_engine(order):
    """AC-007: The rewrite charges what the old engine charged."""
    assert new_pricing(order) == old_pricing(order)
```

- Use recorded or generated inputs without real personal data.
- When the old behavior was a defect, list that input as an explicit exception with its criterion. Do not loosen the comparison.

An exhaustive test runs every combination of a small, finite set of inputs. It needs no library. List what the criterion allows; everything else must be refused:

```python
from itertools import product

from shop.orders import Action, Role, Status, is_allowed

# Copied from AC-009, not from the code.
ALLOWED = {
    (Role.CLERK, Action.EDIT, Status.DRAFT),
    (Role.MANAGER, Action.EDIT, Status.DRAFT),
    (Role.MANAGER, Action.APPROVE, Status.SUBMITTED),
}


@pytest.mark.parametrize(("role", "action", "status"), product(Role, Action, Status))
def test_ac_009_only_listed_combinations_are_allowed(role, action, status):
    """AC-009: Only the listed combinations are allowed."""
    assert is_allowed(role, action, status) == ((role, action, status) in ALLOWED)
```

- Build the combinations from the full enums or lists, so that a new role or status is tested without a change to the test.
- When there are too many combinations to run in the normal suite, use a property test instead.
