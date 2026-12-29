# /// script
# requires-python = ">=3.12"
# dependencies = []
# ///
"""
scaffold_artifacts.py
=====================
Scaffold the architect's on-disk artifact file (SPEC.md) with stub content.
Mirrors the Construct scaffold pattern.

Run this at the START of Phase 4 (Specification Draft) to guarantee the spec
exists. The architect then fills it with real content, including the
Acceptance Criteria section (AC-001, AC-002, ...) defined by the
``tdd-standards`` skill. This prevents the file from being silently skipped if
the agent is interrupted or runs out of context.

Files created (when missing):
    .copilot/specs/SPEC.md

Note: This is a minimal-stub scaffold (the verification gate target).
For a richer programmatic SPEC template, see scaffold_spec.py in this folder.

Usage (agent context):
    uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/architect/scripts/scaffold_artifacts.py"
    uv run "$($env:COPILOT_HOME ?? "$HOME/.copilot")/skills/architect/scripts/scaffold_artifacts.py" --specs-dir .copilot/specs
"""

from __future__ import annotations

import argparse
from pathlib import Path

SPEC_STUB = """\
---
spec_schema_version: 1
version: "0.1"
status: "Draft"
date: "YYYY-MM-DD"
owner: "<lead architect>"
scope_mode: "EXPANSION"
---

# [System Name] - Technical Specification

> **Status:** STUB - awaiting content from architect.
> This file must be filled before the spec is considered complete.

**Version:** 0.1 | **Status:** Draft | **Date:** YYYY-MM-DD

## 1. System Overview

<!-- Goal, scope, business primitives, and what is explicitly out of scope -->

## 2. Module Boundaries

<!-- Directory layout, one-sentence test per module, Mermaid component diagram -->

| Module | Responsibility | Depends On | Depended On By |
| ------ | -------------- | ---------- | -------------- |

### Caller Usage Sketch

<!-- Happy-path and one error-path call per new public module, 5-15 lines each -->

## 3. API Contracts

<!-- Method, path, payload, response, and RFC 9457 errors for every interface -->

## 4. Data Models

<!-- Schemas with field types, nullability, validation, and indexes; read vs write schema -->

## 5. Error Handling

<!-- Error taxonomy, recoverable vs fatal, retry strategy, logging and alerting -->

### Error & Rescue Map

| Codepath / Method | What Can Go Wrong | Exception Class | Rescued? | Rescue Action | User Sees | Tested? |
| ----------------- | ----------------- | --------------- | -------- | ------------- | --------- | ------- |

## 6. Security Considerations

<!-- Auth model, trust boundaries, data sensitivity, secrets, input validation, STRIDE -->

## 7. Performance Requirements

<!-- Latency targets (p50/p95/p99), throughput, bottlenecks, caching, resource limits -->

## 8. Testing Strategy

<!-- Unit scope and coverage target, integration boundaries, E2E scenarios, CI tier -->

## 9. Deployment Considerations

<!-- Target environment, config, migrations, rollback, observability -->

## 10. Open Questions

<!-- Unresolved decisions, each with owner and deadline -->

## 11. Risks

<!-- Likelihood, impact, and mitigation per risk -->

## 12. Deferred Decisions

<!-- Rationale, revisit criteria, and owner per postponed decision -->

## 13. Acceptance Criteria

<!-- One row per user-observable behavior, including error and edge cases.
     Expected values come from an independent source (requirement, hand
     calculation, or known-good fixture). Implementation agents write one
     visible test per criterion that references its ID (see tdd-standards). -->

| ID     | Given          | When     | Then                 | Test Level | Expected Value Source                      |
| ------ | -------------- | -------- | -------------------- | ---------- | ------------------------------------------ |
| AC-001 | [precondition] | [action] | [observable outcome] | unit       | [requirement / hand calculation / fixture] |
"""


def scaffold(specs_dir: Path) -> tuple[list[str], list[str]]:
    """Create the SPEC.md stub. Returns (created, skipped)."""
    created: list[str] = []
    skipped: list[str] = []

    filepath = specs_dir / "SPEC.md"
    filepath.parent.mkdir(parents=True, exist_ok=True)
    if filepath.exists():
        skipped.append(str(filepath))
    else:
        filepath.write_text(SPEC_STUB, encoding="utf-8")
        created.append(str(filepath))

    return created, skipped


def main() -> None:
    parser = argparse.ArgumentParser(description="Scaffold architect on-disk artifact (SPEC.md)")
    parser.add_argument(
        "--specs-dir",
        type=Path,
        default=Path(".copilot/specs"),
        help="Directory for SPEC.md (default: .copilot/specs)",
    )
    args = parser.parse_args()

    created, skipped = scaffold(args.specs_dir)

    print(f"Specs dir: {args.specs_dir.resolve()}")
    print(f"Created: {len(created)} files")
    for f in created:
        print(f"  + {f}")
    if skipped:
        print(f"Skipped (already exist): {len(skipped)} files")
        for f in skipped:
            print(f"  o {f}")

    print("\nThe architect SPEC.md artifact is present.")


if __name__ == "__main__":
    main()
