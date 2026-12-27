# /// script
# requires-python = ">=3.12"
# dependencies = []
#
# # For the type checker only: it checks a script with this header apart from the project.
# [tool.ty.environment]
# extra-paths = ["../../.."]
# ///
"""
scaffold_spec.py
================
Scaffold a structured system specification (SPEC.md) for a module or service.

Generates a fully-formed specification template with all required sections,
pre-filled where information is provided and clearly marked TODO where human
input is needed. Follows the architect skill's SPEC.md template format.

Usage (agent context):
    from skills.architect.scripts.scaffold_spec import scaffold_spec, SpecConfig
    config = SpecConfig(
        module_name="AuthService",
        description="Handles user authentication and session management",
        inputs=["LoginRequest (email, password)", "RefreshTokenRequest"],
        outputs=["AuthToken", "SessionPayload", "AuthError"],
        consumers=["API gateway", "Frontend SPA"],
    )
    print(scaffold_spec(config))

Usage (CLI):
    python scaffold_spec.py --module AuthService --description "Handles auth" \\
        --inputs "LoginRequest" "RefreshTokenRequest" \\
        --outputs "AuthToken" "AuthError" \\
        --consumers "API gateway"
"""

from __future__ import annotations

import sys
from dataclasses import dataclass, field
from datetime import date
from pathlib import Path

# Allow running as a standalone script: ensure the repo root (which owns the
# `tests` package) is importable regardless of the current working directory.
_REPO_ROOT = Path(__file__).resolve().parents[3]
if str(_REPO_ROOT) not in sys.path:
    sys.path.insert(0, str(_REPO_ROOT))

from skills.schema_versions import CURRENT_SCHEMA_VERSIONS  # noqa: E402


_TODO = "<!-- TODO: fill in -->"


# Canonical machine contract: YAML frontmatter checked by verify_spec.py
# against skills/schema_versions.py. Mirrors the
# frontmatter emitted by scaffold_artifacts.py so both producers agree.
def _frontmatter(config: SpecConfig) -> str:
    return (
        "---\n"
        f"spec_schema_version: {CURRENT_SCHEMA_VERSIONS['SPEC.md']}\n"
        f'version: "{config.version}"\n'
        'status: "Draft"\n'
        f'date: "{config.date}"\n'
        f'owner: "{config.author}"\n'
        'scope_mode: "EXPANSION"\n'
        "---\n\n"
    )


@dataclass
class SpecConfig:
    module_name: str
    description: str = _TODO
    version: str = "0.1.0"
    author: str = _TODO
    inputs: list[str] = field(default_factory=list)
    outputs: list[str] = field(default_factory=list)
    consumers: list[str] = field(default_factory=list)
    dependencies: list[str] = field(default_factory=list)
    constraints: list[str] = field(default_factory=list)
    non_goals: list[str] = field(default_factory=list)
    date: str = field(default_factory=lambda: str(date.today()))


def _bullet_list(items: list[str], fallback: str = _TODO) -> str:
    if not items:
        return f"- {fallback}"
    return "\n".join(f"- {item}" for item in items)


def scaffold_spec(config: SpecConfig) -> str:
    """
    Generate a structured SPEC.md document from a SpecConfig.

    Returns
    -------
    str
        Markdown document string ready to write to SPEC.md.
    """
    return (
        _frontmatter(config)
        + f"""# Specification: {config.module_name}

> v{config.version} | {config.date} | Author: {config.author}  
> Status: DRAFT — pending architect review
> **Status:** STUB - awaiting content from architect. Remove this line once every TODO marker is filled.

---

## 1. System Overview

{config.description}

---

## 2. Module Boundaries

### 2.1 Consumers (who calls this)

{_bullet_list(config.consumers)}

### 2.2 Dependencies (what this calls)

{_bullet_list(config.dependencies)}

### 2.3 What this module does NOT do

{_bullet_list(config.non_goals, fallback="TODO: list explicit non-goals")}

### 2.4 Data Flows

```
{_TODO}
# Example:
# LoginRequest -> validate credentials -> check rate limit -> issue AuthToken
# Each arrow = a transformation or IO operation; label with data shape
```

### 2.5 Caller Usage Sketch

- {_TODO} (happy-path and one error-path call a consumer would write, 5-15 lines each)

---

## 3. API Contracts

### 3.1 Inputs

{_bullet_list(config.inputs)}

### 3.2 Outputs

{_bullet_list(config.outputs)}

### 3.3 Errors

- {_TODO} (list all error types this module can produce, with HTTP status or error code)

### 3.4 Invariants (always true)

- {_TODO} (conditions that must hold at all times, e.g. "token is always signed")

### 3.5 Preconditions (caller's responsibility)

- {_TODO} (what the caller must ensure before invoking this module)

### 3.6 Postconditions (this module guarantees)

- {_TODO} (what this module guarantees on success)

---

## 4. Data Models

- {_TODO} (schemas with field types, nullability, validation rules, and indexes)

---

## 5. Error Handling

- {_TODO} (error taxonomy, recoverable vs fatal, retry strategy, logging obligations)

### Error & Rescue Map

| Codepath / Method | What Can Go Wrong | Exception Class | Rescued? | Rescue Action | User Sees | Tested? |
|-------------------|-------------------|-----------------|----------|---------------|-----------|---------|
| {_TODO} | {_TODO} | {_TODO} | {_TODO} | {_TODO} | {_TODO} | {_TODO} |

---

## 6. Security Considerations

- {_TODO} (auth model, trust boundaries, data sensitivity, secrets, input validation)

---

## 7. Performance Requirements

{_bullet_list(config.constraints, fallback="TODO: latency, throughput, and resource constraints")}

---

## 8. Testing Strategy

- {_TODO} (unit scope and coverage target, integration boundaries, CI tier)

---

## 9. Deployment Considerations

- {_TODO} (target environment, config, migrations, rollback, observability)

---

## 10. Open Questions

| # | Question | Owner | Decision |
|---|----------|-------|----------|
| 1 | {_TODO}  | {_TODO} | OPEN |

---

## 11. Risks

- {_TODO} (likelihood, impact, and mitigation per risk)

---

## 12. Deferred Decisions

- {_TODO} (rationale, revisit criteria, and owner)

---

## 13. Acceptance Criteria

One row per user-observable behavior, including error and edge cases. Expected values come from an
independent source (requirement, hand calculation, or known-good fixture). Implementation agents write one
visible test per criterion that references its ID (see the `tdd-standards` skill).

| ID | Given | When | Then | Test Level | Expected Value Source |
|----|-------|------|------|------------|-----------------------|
| AC-001 | {_TODO} | {_TODO} | {_TODO} | unit | {_TODO} |
| AC-002 | {_TODO} | {_TODO} | {_TODO} (error case) | unit | {_TODO} |

---

## Revision History

| Version | Date | Author | Change |
|---------|------|--------|--------|
| 0.1.0 | {config.date} | {config.author} | Initial scaffold |

---

_Generated by `architect/scripts/scaffold_spec.py`. Fill all `{_TODO}` markers before handoff to `implementer`._
"""
    )


def main() -> None:
    import argparse

    parser = argparse.ArgumentParser(description="Scaffold a SPEC.md for a module or service")
    parser.add_argument("--module", required=True, help="Module or service name")
    parser.add_argument("--description", default=_TODO, help="One-sentence purpose")
    parser.add_argument("--version", default="0.1.0")
    parser.add_argument("--author", default=_TODO)
    parser.add_argument("--inputs", nargs="*", default=[], help="Input types/contracts")
    parser.add_argument("--outputs", nargs="*", default=[], help="Output types/contracts")
    parser.add_argument("--consumers", nargs="*", default=[], help="Modules that call this")
    parser.add_argument("--dependencies", nargs="*", default=[], help="Modules this calls")
    parser.add_argument("--constraints", nargs="*", default=[], help="Non-functional requirements")
    parser.add_argument("--non-goals", nargs="*", default=[], dest="non_goals")
    parser.add_argument("--output", default=None, help="Write to file (default: stdout)")
    args = parser.parse_args()

    config = SpecConfig(
        module_name=args.module,
        description=args.description,
        version=args.version,
        author=args.author,
        inputs=args.inputs,
        outputs=args.outputs,
        consumers=args.consumers,
        dependencies=args.dependencies,
        constraints=args.constraints,
        non_goals=args.non_goals,
    )

    output = scaffold_spec(config)

    if args.output:
        from pathlib import Path

        Path(args.output).write_text(output, encoding="utf-8")
        print(f"[OK] Spec written to {args.output}")
    else:
        print(output)


if __name__ == "__main__":
    main()
