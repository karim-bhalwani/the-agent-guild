# Pre-Landing Review Checklist

> Reusable checklist for pre-merge code review. Used by `guardian`, `release-manager`, and any agent performing pre-landing quality checks.

## Instructions

Review the diff (e.g., `git diff origin/main`) for the issues listed below. Be specific: cite `file:line` and suggest fixes. Skip anything that is fine. Only flag real problems.

**Three-phase review:**

- **Phase 0 (SCOPE AUDIT):** Run Scope Drift Detection first (see guardian SKILL.md). Informational, does not block merge.
- **Phase 1 (CRITICAL):** Run these categories next. These block merge.
- **Phase 2 (INFORMATIONAL):** Run remaining categories. These are advisory and go in the PR body but do not block merge.

During Phase 2, run the [Impact Proof](impact-proof.md) lane when the diff changes a public contract, shared state, schema or serialization, lifecycle timing, external-library semantics, a central safety path, or has disproportionate downstream reach. Limit the lane to one or two Central Safety Invariants.

**Output format:**

```text
Pre-Landing Review: N issues (X critical, Y informational)

**CRITICAL** (blocking merge):
- [file:line] Problem description
  Fix: suggested fix

**INFORMATIONAL** (non-blocking):
- [file:line] Problem description
  Fix: suggested fix
```

If no issues found: `Pre-Landing Review: No issues found.`

Be terse. For each issue: one line describing the problem, one line with the fix. No preamble, no summaries, no "looks good overall."

---

## Phase 1 - CRITICAL (Blocks Merge)

### SQL & Data Safety

- String interpolation in SQL queries (use parameterized queries or ORM methods exclusively)
- TOCTOU races: check-then-set patterns that should be atomic operations
- `UPDATE` or direct writes bypassing validation on fields that have constraints
- N+1 queries: missing eager loading for associations used in loops
- Raw SQL without parameterization in any ORM bypass

### Race Conditions & Concurrency

- Read-check-write without uniqueness constraint or retry on conflict
- Concurrent access to shared state without locking or atomic operations
- Status transitions that lack atomic compare-and-swap guards
- Unsanitized user input rendered as HTML/JS (XSS via `html_safe`, `raw()`, `Markup()`, `|safe`)

### LLM Output Trust Boundary

- LLM-generated values (emails, URLs, names) written to DB or used in operations without format validation
- Structured tool output (arrays, dicts) accepted without type/shape checks before database writes
- LLM output used in shell commands, SQL queries, or file paths without sanitization (injection via LLM)
- Prompt injection vectors: user input concatenated directly into system prompts without escaping

### Authentication & Authorization

- Missing authorization checks on new endpoints or data access paths
- Direct object reference without ownership validation (IDOR)
- Secrets, tokens, or API keys hardcoded in source or committed to config files
- Authentication bypass: endpoints accessible without valid session/token

---

## Phase 2 - INFORMATIONAL (Non-Blocking)

### Conditional Side Effects

- Code paths that branch on a condition but forget to apply a side effect on one branch, creating inconsistent state
- Log messages that claim an action happened but the action was conditionally skipped

### Hidden Failures

Look for code that fails without anyone noticing. Name the failure that would be hidden and who would act on the wrong result. An error that is logged and re-raised, or a fallback that is documented and visible to the caller, is not a finding.

- An error turned into an empty list, `null`, zero, or a default that the caller cannot tell apart from a real result
- A caught error that is only logged, after which the code continues as if the step had worked
- A job, pipeline, or script that reports success after it skipped records, files, or steps, or that ignores a failed command's exit code
- An asynchronous task whose failure nobody awaits or checks

### Magic Numbers & String Coupling

- Bare numeric literals used in multiple files that should be named constants
- Error message strings used as query filters elsewhere (tight string coupling)

### Dead Code & Consistency

- Variables assigned but never read
- Comments/docstrings that describe old behavior after the code changed
- Inconsistent naming, logging, or error handling patterns across modules
- Abandoned feature flags or stale configuration

### Test Gaps

- Missing negative-path tests (error cases, boundary conditions, empty inputs)
- Security enforcement features (auth, rate limiting) without integration tests verifying the enforcement path
- Assertions on presence without checking format or value constraints
- Missing mock assertions to verify side effects that should NOT happen
- Acceptance criteria (`AC-*`) in the spec with no test referencing their ID, or a missing TDD Evidence section without a recorded exemption (see `tdd-standards`)
- TDD anti-gaming violations: expected values computed by the code under test, production branches on test inputs, mocking the unit under test, loosened assertions or tolerances, or unexplained test edits after Red. These are High and block the gate.
- Review deleted test files, new skip markers (for example, `@pytest.mark.skip` or `it.skip`), focused-only selectors (for example, `.only` or `test.only`), and test files with more than about 25% of lines changed. Treat these as review triggers, not automatic defects; determine whether prior coverage was removed or the edit is an intentional restructure.
- Loosened checks: a wider lint, type-check, or coverage exclusion, a disabled rule, a lower threshold, or a CI step that may now fail (`continue-on-error`, `|| true`). Look in `pyproject.toml`, linter and ignore files, and workflows. Without a stated reason that holds for the whole project, grade it High. A reason such as "to make the build pass" does not count.

### Type Safety & Coercion

- Missing type hints on new public functions or method signatures
- Values crossing serialization boundaries (Python to JSON to JS) where type could silently change
- Hash/digest inputs that don't normalize types before serialization

### Performance Signals

- O(n*m) lookups in loops instead of indexed lookups (dict/set)
- In-memory filtering of full result sets that could be a database WHERE clause
- Missing pagination on endpoints that return unbounded collections
- Synchronous I/O in async contexts
- Spark shuffle volume and unnecessary wide transformations; review skew and partition strategy, including rebalance/repartition decisions and broadcast suitability
- SQL predicates must be SARGable; reject leading wildcard or wrapping indexed columns in functions unless measured; review PII masking and least-privilege result exposure

### Crypto & Entropy

- `random.random()` for security-sensitive values (use `secrets` module instead)
- Non-constant-time comparisons (`==`) on secrets or tokens (use `hmac.compare_digest`)
- Truncation of data instead of hashing (less entropy, easier collisions)

### Design Smells (Baseline)

Fallback baseline for structural quality. Repository standards and the Construct override it. Skip any smell a configured linter or formatter already enforces. Each is a judgement call: flag it only when the diff introduces or worsens it, and grade it Low.

- **Mysterious name**: a name that needs the body read to understand what it does
- **Duplicated logic**: the same rule implemented in two places that must change together
- **Long function or parameter list**: a unit doing several jobs, or callers passing values that belong together as one object (data clump)
- **Feature envy**: a function that mostly reads or writes another module's data
- **Shotgun surgery**: one conceptual change requiring scattered edits across many files
- **Divergent change**: one module edited for several unrelated reasons
- **Primitive obsession**: raw strings or numbers standing in for a domain concept with rules (IDs, money, units)
- **Repeated switches**: the same type or status branching duplicated in several places
- **Speculative generality**: hooks, parameters, or abstractions with no current caller
- **Message chains and middle men**: long `a.b().c().d()` navigation, or a class that only forwards calls

#### Code Judo (Structural Simplification)

Look past local cleanup for a reframing that preserves behavior and deletes complexity. These keep the Design Smells grading (Low) except where noted:

- **Missed deletion**: a restructuring that uses the existing architecture better would make whole branches, flags, helpers, or layers disappear. Name the reframing and what it removes; "this could be cleaner" without a concrete move is not a finding.
- **Ad-hoc branching in shared flows**: new one-off conditionals or feature checks scattered into an existing path instead of living in a dedicated helper, module, or state machine
- **File crosses 1,000 lines**: the diff pushes a source file from under 1,000 lines to over 1,000. Grade Medium when the growth adds an unrelated responsibility (pattern rot); otherwise Low. Waive when the file stays clearly organized for a stated structural reason, and never grade it above Medium.
- **Two ways to do one task**: the diff adds a second path (legacy dual-path, parallel helper, duplicate entry point) for an operation that already has one, instead of migrating callers and deleting the old path

### Impact Proof Triggers

- Public API, configuration, schema, or serialization contract changed
- Shared mutable state, cache, concurrency, or lifecycle timing changed
- Correctness depends on undocumented or version-sensitive library behavior
- Central authorization, validation, routing, or orchestration path changed
- Small diff can affect many callers, workers, persisted records, or user flows
- A behavior-preserving refactor claims equivalence

For a behavior-preserving refactor, a passing baseline/replay without a canary showing that
the equivalence check detects a behavior change is **Unproven**. Do not call equivalence
verified from passing tests or unchanged test counts alone.

For a triggered review, report changed behavior beyond the visible diff, one or two Central Safety Invariants, the Proof Level for each, confirmed failures as findings, and disproved risks as Cleared Risks. Mark unavailable proof as Unproven.

---

## Gate Classification Summary

```text
CRITICAL (blocks merge):               INFORMATIONAL (in PR body):
├─ SQL & Data Safety                    ├─ Conditional Side Effects
├─ Race Conditions & Concurrency        ├─ Hidden Failures
├─ LLM Output Trust Boundary            ├─ Magic Numbers & String Coupling
└─ Authentication & Authorization       ├─ Dead Code & Consistency
                                        ├─ Test Gaps
                                        ├─ Type Safety & Coercion
                                        ├─ Performance Signals
                                        ├─ Crypto & Entropy
                                        └─ Design Smells (Baseline)
```

---

## Suppressions - DO NOT Flag These

The following patterns are explicitly suppressed. Flagging them wastes reviewer and author time.

- **Redundant but readable guards**: e.g., `if x is not None` when `x` is already guaranteed non-None by a prior check, but the guard aids readability
- **Threshold/constant values without comments**: thresholds change during tuning, comments rot faster than the values
- **Assertions that could be marginally tighter**: if the assertion already covers the behavior under test, don't recommend tightening
- **Consistency-only suggestions**: wrapping a value in a conditional just to match how another constant is guarded elsewhere
- **Regex edge cases for constrained inputs**: if the input is already validated upstream, don't flag theoretical regex bypasses
- **Tests that exercise multiple guards simultaneously**: tests don't need to isolate every guard into a separate case
- **Harmless no-ops**: e.g., filtering for an element that is never present in the collection
- **Changes already addressed in the diff**: read the FULL diff before commenting. If the author already fixed an issue in a later hunk, don't flag the earlier state.
- **Import ordering quibbles**: these are enforced by linters (`ruff`, `isort`), not by reviewers
- **Type hint completeness on private/internal functions**: focus type hint enforcement on public interfaces only
