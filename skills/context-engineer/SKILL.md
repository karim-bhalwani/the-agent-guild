---
name: context-engineer
description: "Set up and maintain project context: the Construct (project context files), tiered context loading, decision records, bug-solution tracking. USE FOR: project setup, environment audits, and generating or updating context files. DO NOT USE FOR: system architecture (use architect), knowledge-mem persistence (use llm-mem), feature code (use implementer), or runtime bugs (use systematic-debugging)."
user-invocable: false
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.4"
  updated: "31-December-2026"
  dependencies: []
---

# Context Engineer Skill - Project Context & Memory

> Version: 2.0.4 | Updated: 31-December-2026 | Architect: Karim Bhalwani | Tiered: core (~150 lines) + on-demand references

Unified reference for project initialization, context management, and persistent memory.

## Construct Structure

```text
.copilot/context/
  PROJECT_CONTEXT.md   -- Tier 1: always loaded (< 200 lines)
  ORIENTATION.md       -- Tier 1: 5-minute quick-start summary
  ARCHITECTURE.md      -- Tier 2: loaded by task match
  CODEBASE_PATTERNS.md -- Tier 2: loaded by task match
  AGENT_GUIDE.md       -- Tier 2: loaded by task match
  DECISIONS.md         -- Tier 3: loaded on reference

.copilot/state/
  SESSION_STATE.md     -- Pipeline checkpoint for cross-session resume

.copilot/specs/
  SPEC.md              -- Written by Architect; consumed by Developer and Guardian

.copilot/artifacts/
  review-report.md     -- Produced by Guardian; persisted by orchestrator or Release Manager
```

Brownfield Discovery and Greenfield Interview use the same six-file Construct format. Brownfield uses `[CONFIRMED]` for code-verified findings; Greenfield uses `[DECLARED]` for user-approved intent.

`AGENT_GUIDE.md` is the highest-value Construct output: it records safe extension points and do-not-touch zones for agents.

Every Construct section should answer what an AI agent needs to know to work safely in the project.

`ARCHITECTURE.md` documents module responsibilities, data flows as a Mermaid diagram, the request lifecycle, external integrations, and technical debt.

### Artifact Directory Convention

| Path                                    | Producer  | Consumer(s)         | Overwrite Policy               |
| --------------------------------------- | --------- | ------------------- | ------------------------------ |
| `.copilot/specs/SPEC.md`                | Architect | Developer, Guardian | Overwritten per spec cycle     |
| `.copilot/specs/SPEC-<feature-name>.md` | Architect | Developer, Guardian | Parallel workstream convention |
| `.copilot/artifacts/review-report.md`   | Guardian (returns inline) | Orchestrator, Release Manager | Persisted verbatim; overwritten per review |
| `.copilot/artifacts/investigation-report.md` | Debug Detective (returns inline) | User, Senior Developer | Saved from the inline report per investigation |

Producers create directories if needed. Files always reflect "latest" (no versioning).

## Declared Partial Discovery

Before a Quick Surface Scan or Targeted Dig, obtain the user's confirmation and record exactly one declaration in `PROJECT_CONTEXT.md`: `Construct mode: quick-surface-scan (authorized YYYY-MM-DD)` or `Construct mode: targeted-dig (authorized YYYY-MM-DD)`. The declaration records agent-reported authorization; it is not independently verified.

### Discovery Modes and Definition of Done

- **Full Archaeological Dig:** Explore all 10 layers and produce all six complete files. Remove any partial declaration and leave no INCOMPLETE status.
- **Quick Surface Scan:** Explore only Layers 1-3, then synthesize without a continue prompt. Scaffold all six files; complete `PROJECT_CONTEXT.md` and `AGENT_GUIDE.md`; mark the other four `> **Status:** INCOMPLETE - Quick Surface Scan explored only Layers 1-3`.
- **Targeted Dig:** Confirm the selected layers and files before exploring. Produce only confirmed files. If a requested file depends on unselected layers, explain the gap and ask whether to add those layers or proceed with an INCOMPLETE reason. Scaffold all six files and mark every unfinished file `> **Status:** INCOMPLETE - <non-empty reason>`.
- If exploration is interrupted before its confirmed scope is complete, stop and ask whether to switch to a Targeted Dig before writing partial output. The user must confirm that the completed layers and selected files are in the targeted scope. Do not create partial files or mark files INCOMPLETE without that separate confirmation and one valid declaration.
- **Any authorized partial mode:** Pass verification only with exactly one valid, dated declaration for a known mode, complete `PROJECT_CONTEXT.md` and `AGENT_GUIDE.md`, and exactly one non-empty INCOMPLETE reason for every other unfinished file. Malformed, undated, invalid-date, unknown-mode, or duplicate declarations fail. Replace all plain STUB statuses. A partial declaration with no INCOMPLETE files is stale. `verify_construct.py --require-complete` rejects every partial state.

The verifier accepts a partial Construct only under those conditions. `verify_construct.py --require-complete` rejects every partial state. Full Discovery removes the declaration and leaves no INCOMPLETE status.

### Shared Source Detection

Before classifying a repository as greenfield, inspect source files outside `.copilot/`, excluding `.git`, `node_modules`, and `.venv`. Count files with these extensions case-insensitively: `.py`, `.ts`, `.js`, `.cs`, `.java`, `.go`, `.rs`, `.rb`, `.cpp`, `.c`, `.kt`, `.swift`, `.sql`, `.ipynb`, `.scala`, `.r`, `.ps1`, `.sh`, `.php`, `.tsx`, `.jsx`, `.tf`, and `.bicep`. Include SQL files under dbt `models/` directories.

README, license, documentation, CI and configuration files, and empty package directories alone are scaffolding, not meaningful source. If at least one source file or dbt model exists, stop the greenfield interview and redirect the user to Brownfield Discovery.

### Tiered Loading

- **Tier 1** (< 200 lines): Identity, tech stack, critical rules. Loaded at session start.
- **Tier 2**: Architecture, patterns, agent guide. Load per these explicit triggers:
  - `ARCHITECTURE.md`: load when the task involves adding, removing, or evaluating components or dependencies
  - `CODEBASE_PATTERNS.md`: load when the task involves writing, reviewing, or refactoring code
  - `AGENT_GUIDE.md`: load when the task involves coordinating between agents or reviewing agent output
- **Tier 3**: Decision log, historical context. Loaded only when referenced.

## Smart Project Initialization

### Scan Phase

1. Detect frameworks: `pyproject.toml`, `package.json`, `requirements.txt`, `Cargo.toml`
2. Detect test runners: pytest, jest, go test
3. Detect CI: `.github/workflows/`, `Jenkinsfile`, `azure-pipelines.yml`
4. Detect infrastructure: `Dockerfile`, `docker-compose.yml`, `terraform/`, `bicep/`

### Draft Phase

- Generate Tier 1 context from scan results
- Tier 2/3 files are populated from brownfield-discovery findings (brownfield) or greenfield-interview outputs (greenfield). If no such input exists for a Tier 2/3 file, populate it with the `[UNKNOWN]` sections required by the template and an inline note, so `verify_construct.py` passes without speculative content.
- Mark items as `[CONFIRMED]`, `[DECLARED]`, `[INFERRED]`, or `[UNKNOWN]`
- If the ORIENTATION template is unreadable, generate it from this structure; do not block. Cover the project purpose, tech stack, how to run it, key paths, domain glossary, and current state in about 500-800 words. Include confirmed facts only.

### Validate Phase

- Cross-reference context with actual code
- Verify build/test commands actually work
- Flag stale or contradictory information

## Session State Management

Agents persist pipeline progress to `.copilot/state/SESSION_STATE.md` for cross-session resume. Follow the Session resume and Session state write rules in `core-behavior.instructions.md` Section 6 (Project Context Protocol) for startup/checkpoint/completion procedures. If `core-behavior.instructions.md` or its Section 6 is not available, do not improvise a resume procedure; use `session_state_schema.md` as the sole source for checkpoint structure and report the missing reference to the user.

Read-only agents (guardian, debug-detective) return reports and state blocks inline; the orchestrator or user persists them. Guardian's review report is persisted verbatim by the orchestrator or release-manager.

Use [continuation-contract.md](./references/continuation-contract.md) for phase handoffs and debugging resumptions. Load when resuming a phase or debugging a handoff. It records decisions and validation evidence without copying terminal transcripts into a new chat.

Load [session_state_schema.md](./references/session_state_schema.md) for the full schema. Load when creating or validating session checkpoints. Keep `SESSION_STATE.md` under 60 lines. Cache `add` and `clear` are disabled pending secure path handling; do not use them to update session state.

## Context Update Protocol

All write operations to context files follow this ordered priority list:

1. **Read before write**: always read existing context before any update; never overwrite blindly
2. **Date decisions only**: give each new or changed entry in `DECISIONS.md` a date and reason. Do not add "Updated" lines to context files; Git history records those changes.
3. **Confidence override hierarchy**: look up the existing marker (row) against the incoming marker (column):

   | Existing \ Incoming | `[CONFIRMED]` | `[DECLARED]` | `[INFERRED]` | `[UNKNOWN]` |
   | ------------------- | ------------- | ------------ | ------------ | ----------- |
   | `[CONFIRMED]`       | Replace       | No-op        | No-op        | No-op       |
   | `[DECLARED]`        | Replace       | Replace      | No-op        | No-op       |
   | `[INFERRED]`        | Replace       | Replace      | Replace      | No-op       |
   | `[UNKNOWN]`         | Replace       | Replace      | Replace      | No-op       |

4. **Supersede, don't delete**: move deprecated decisions to `[SUPERSEDED]` with a link to the replacement
   Rule 4 applies to entries in `DECISIONS.md` only. For all other context files, "Replace" in the table means overwrite in place.
5. **Surface unknowns**: `[UNKNOWN]` items are always surfaced to the user

## Definition of Done

Apply the **Context Update Protocol** when producing or updating any context file. All of the following must be true:

- [ ] Tier 1 `PROJECT_CONTEXT.md` exists and is under 200 lines
- [ ] All detected items marked `[CONFIRMED]`, `[DECLARED]`, `[INFERRED]`, or `[UNKNOWN]`
- [ ] Build and test commands verified (actually run, not assumed)
- [ ] No `[UNKNOWN]` items remain without an inline note in `PROJECT_CONTEXT.md` explaining why the value could not be determined (e.g., `[UNKNOWN] - no package manifest found`)
- [ ] Context files are consistent with actual codebase state

## Constraints

- Does NOT write application code or tests
- Does NOT generate speculative documentation: every item must cite a file path, command output, or user statement. `[INFERRED]` items must name the evidence they were derived from (e.g., `[INFERRED] pytest - conftest.py present`); items with no evidence are marked `[UNKNOWN]`, never guessed.
- For confidence-level override rules, see **Context Update Protocol** above

## Evidence-Only Documentation

Every Construct claim traces to a file, line, command output, or user statement. Describe only what the code demonstrably does, not what it was intended to do. Each inference names the confirmed evidence it derives from.

| Tag | Meaning |
| --- | --- |
| `[CONFIRMED]` | Directly observed in code or tool output. |
| `[INFERRED]` | Logically derived from confirmed facts; never speculative. |
| `[TECH DEBT]`, `[SECURITY RISK]`, `[RELIABILITY RISK]` | Confirmed issues, not predictions. |

## Integration Points

- **brownfield-discovery**: Produces `[CONFIRMED]` findings for the Construct
- **greenfield-interview**: Produces `[DECLARED]` founding documents
- **architect**: Consumes the Construct as primary input
- **tdd-standards**: TDD Evidence and Guardian's AC-mapping findings feed into retrospective tracking
- **Debug Detective**: Returns an investigation report inline; the orchestrator or user saves it to `.copilot/artifacts/investigation-report.md` when requested.
- **memory tool**: Cross-session facts stored via Copilot Memory

## Scripts

> **Missing script fallback**: If a referenced script does not exist at the expected path, halt the current phase, report the exact missing path to the user, and do not continue until the user confirms the script is available or explicitly authorizes skipping it. Do not attempt to recreate the script.
>
> **Verification failure**: If a verification script exits non-zero, stop the current phase, report the exact failing files or sections to the user, and do not proceed to the next phase until the user confirms the issue is resolved.

- [scripts/scaffold_construct.py](./scripts/scaffold_construct.py) - Create stub files for all 6 Construct documents. Run at the start of the documentation phase. Mode: `--mode greenfield` or `--mode brownfield`.
- [scripts/verify_construct.py](./scripts/verify_construct.py) - Verification gate for complete and declared-partial Constructs. `--require-complete` rejects every partial state.
- [scripts/scaffold_session_state.py](./scripts/scaffold_session_state.py) - Create `.copilot/state/SESSION_STATE.md` from the schema template. Idempotent; does not overwrite existing files.
- [scripts/verify_session_state.py](./scripts/verify_session_state.py) - Verify `SESSION_STATE.md` exists and contains all required schema sections and a valid `Status:` value.
- [scripts/context_cache.py](./scripts/context_cache.py) - Query or list existing `## Context Cache` entries in `SESSION_STATE.md`. The `add` and `clear` commands are disabled pending secure path handling.

## References

Load on demand for specific sub-tasks:

- [templates-and-retrospectives.md](./references/templates-and-retrospectives.md) - Memory system templates (bug log, ADR, key facts, work history), retrospective workflow, rework tracking, workflow effectiveness audit, environment auditing, and 5-minute orientation details. Load when conducting retrospectives or project memory work.
- [context_snippet.md](./references/context_snippet.md) - Context snippet template for consistent format and tiered citations. Load when creating a context snippet.
- [orientation_template.md](./references/orientation_template.md) - 5-Minute Orientation template. Load when producing or updating `ORIENTATION.md`.
- [session_state_schema.md](./references/session_state_schema.md) - Session State schema for cross-session resume. Load when creating or validating session checkpoints.
- [entropy_audit.md](./references/entropy_audit.md) - Entropy Audit checklist for quarterly audits, including instruction and skill context hygiene. Load when auditing context entropy.
- [pipeline-loop.md](./references/pipeline-loop.md) - Cross-session iteration tracking and 3-strike circuit breaker for the Release Manager / Senior Developer / Guardian review cycle. Load when participating in that review cycle.
- [context-cache-protocol.md](./references/context-cache-protocol.md) - HIT/MISS and fallback behavior for the session context cache. Load when querying or updating the context cache.
