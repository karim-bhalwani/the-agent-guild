---
name: task-routing
description: "Decide whether to delegate a task to another agent or do it yourself, using sequentiality, decomposability, and cost-benefit checks. USE FOR: delegation decisions and avoiding coordination anti-patterns. DO NOT USE FOR: executing delegated work (use subagent-execution), writing plans (use concise-planning), or single-step tasks."
user-invocable: false
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.4"
  updated: "31-December-2026"
  source: "Extracted from copilot-instruction.instructions.md Section 9 to reduce auto-loaded context"
  dependencies: []
---

# Task Routing Protocol

**Profile paths:** `<copilot-home>` means `COPILOT_HOME` when set,
otherwise `~/.copilot`. Resolve it to an absolute path in the active shell.

> Version: 2.0.4 | Updated: 31-December-2026 | Architect: Karim Bhalwani |

## When to Load This Skill

Load this skill before delegating any task to another agent. If you are handling the task yourself, you do not need this.

---

## Agent Invocation & Delegation Matrix

Use this matrix to quickly map a problem/domain to the designated specialist agent:

| Problem Domain / Task Type                     | Recommended Agent       | Trigger / Example Request                               |
| ---------------------------------------------- | ----------------------- | ------------------------------------------------------- |
| Greenfield new idea or project initiation      | `@greenfield-interview` | "I want to start a new SaaS analytics app"              |
| Brownfield codebase onboarding & mapping       | `@brownfield-discovery` | "Map this legacy codebase and generate context"         |
| System design, API contracts, SPEC authoring   | `@architect`            | "Design a REST API with JWT auth and RBAC"              |
| General feature implementation, bug fixes      | `@senior-developer`     | "Implement auth module according to SPEC.md"            |
| Warehouse modeling, pipelines, PySpark, dbt    | `@data-engineer`        | "Build Bronze-to-Silver PySpark deduplication pipeline" |
| RAG, LLM agents, embeddings, prompt systems    | `@ai-engineer`          | "Build RAG vector pipeline with Azure OpenAI"           |
| T-SQL, warehouse queries, query tuning         | `@data-analyst`         | "Show top 10 customers by revenue and optimize query"   |
| Statistical tests, EDA, ML models, forecasting | `@data-scientist`       | "Profile dataset and train churn prediction model"      |
| Complex root-cause analysis, production bugs   | `@debug-detective`      | "Debug 500 error on checkout with stack trace"          |
| Code review, security audit, quality gates     | `@guardian`             | "Review src/api for OWASP risks and adherence to spec"  |
| CI/CD, GitHub Actions, Docker, deployments     | `@release-manager`      | "Set up GitHub Actions CI/CD release workflow"          |
| Prompt engineering and prompt refinement       | `@prompt-builder`       | "Improve this system prompt for classification"         |

---

## Quick-Fix Fast Lane

Load the installed [`<copilot-home>/skills/implementer/SKILL.md`](../implementer/SKILL.md#execution-contract)
before deciding whether the task qualifies. Use `<copilot-home>/skills/implementer/SKILL.md`
as the `read_file` path without a Markdown anchor. Resolve `<copilot-home>` as above; do not resolve
harness skill paths from the developer's project. Relative bundle links resolve from
the containing installed file, not the workspace directory.

Implementer's Execution Contract owns eligibility and proof. Eligible fixes and refactoring
use its mini-contract without delegation checks, a mandatory spec, or an automatic review
handoff. Honor explicitly requested reviews and existing sensitive-change review gates.
Line count alone never permits the shortcut; reclassify if scope grows or risk is unknown.

For ineligible work, retain formal design and approval requirements and use the six checks
below to decide delegation. Sensitive and protected changes cannot take the low-risk path.

---

## The Six Checks

Use these checks as judgment aids, not numerical thresholds. User requests, required review
gates, host capabilities, and higher-priority instructions remain authoritative.

1. **Sequentiality:** Keep a continuous reasoning trace together. Delegate independent work, not
   steps that depend on each other's intermediate results.
2. **Decomposability:** Delegate only bounded tasks with clear inputs, outputs, and ownership.
   Parallel writers need disjoint paths or isolated workspaces.
3. **Domain complexity and risk:** Keep tightly coupled, stateful work together. High impact can
   justify an independent judge even when parallel implementation would not help.
4. **Competence:** Use a specialist when its relevant expertise adds value. Do not rely on a
   self-estimated percentage as an accuracy measurement.
5. **Tool and context needs:** Consider whether a worker can obtain needed evidence with its
   allowed tools and a bounded context. A tool-call count alone is not a decision rule.
6. **Cost and benefit:** Weigh expected quality, elapsed time, token use, coordination, and
   verification against direct work. Do not assume parallel work is faster or more accurate.

Choose **direct**, **direct + independent judge**, or **coordinator + workers + judge**.
The judge is separate from the author and read-only; the coordinator verifies evidence and
integrates results. A judge can add assurance without splitting implementation.

### Default Posture

**Prefer self-sufficiency.** Delegation is a cost (context loss, token overhead, error amplification risk), not a free upgrade.

If the checks do not justify delegation, keep the work direct. Honor explicitly requested or
required reviews even when implementation stays direct. If a required independent reviewer is
unavailable, report the limitation and do not claim independent sign-off or bypass its gate.
Where a review is optional, label any self-review as degraded.

## Coordination Anti-Patterns

These patterns can degrade agent system performance. Avoid them.

| Anti-Pattern                                              | Why It Fails                                   | Better Alternative                                     |
| --------------------------------------------------------- | ---------------------------------------------- | ------------------------------------------------------ |
| **Independent swarm** (parallel agents, no communication) | Errors can propagate without coordination     | Centralized topology with manager reviewing outputs    |
| **Multi-agent for sequential tasks**                      | Splits reasoning chain, fragments context      | Single agent with full context                         |
| **Delegation without clear benefit**                      | Adds coordination and token cost              | Handle internally unless a specialist adds value       |
| **Peer-to-peer debate for precision tasks**               | Error cascades without central filter          | Manager-worker topology with Guardian gate             |
| **Tool-heavy work without a bounded handoff**             | Coordination can consume the available context | Give one agent a focused task and tool set            |
| **Auto-retry without state transition**                   | Compounds errors in a loop                     | FSM with explicit recovery state and 3-strike limit    |
| **Unbounded context forwarding**                          | Dumps irrelevant history into downstream agent | Compiled context: only pass decisions, schemas, errors |

## Context Isolation

See `<copilot-home>/skills/subagent-execution/SKILL.md` section "Context Mode: Fresh vs Inherited" for the canonical rules. Summary: default to fresh context (task spec, file paths, acceptance criteria only); use inherited context only when explicitly justified (continuation, prior-attempt awareness).

For structured multi-task execution with two-stage review, load `<copilot-home>/skills/subagent-execution/SKILL.md`.

## Spec-phase Agent Routing

### Gate 0 routing decision

After writing `SPEC.md`, the Architect gives the user a paste-ready redirect to manually select Senior Dev, Data Eng, AI Eng, or Data Scientist. Each reads `SPEC.md` directly; the SPEC and its Acceptance Criteria (`AC-*`, proven by visible tests per `tdd-standards`) are the contract. The user makes the routing decision, which the Architect records in `SESSION_STATE.md`. Diagnosis-only debugging goes to read-only `@debug-detective`; fixes go to `@senior-developer`.

### architect vs feature-plan

- `architect.agent.md` - Produces `SPEC.md`. Designs module boundaries, API contracts, data models. Decides `Scope: HOLD/EXPANSION/REDUCTION`.
- `concise-planning` feature plan - No SPEC. Ad-hoc fast-lane planning for one-off tasks outside the spec pipeline. **DO NOT USE FOR:** designs that need module boundaries or contracts (use architect).

### Data Analyst routing

The Architect does not route to `data-analyst`. Data Analyst remains a utility agent reachable via three paths: `@data-analyst` mention or selection, a Guardian user redirect for SQL-heavy code (`Next: select @data-analyst and paste: <query and relevant context>`), and peer delegation from Senior Developer / Data Engineer per the 6-check protocol above. **DO NOT** invent an Architect-to-Data-Analyst route.

SQL deliverables from `@data-analyst` that require review go to `@guardian` (injection risks, performance, output correctness); a PASS result follows the normal user redirect: `Next: select @release-manager and paste: <report>`.

## Validation

- State the selected execution path and cite the decisive checks from this protocol.
- Confirm the chosen agent owns the domain and receives a bounded objective, required context, expected output, and stop condition.
- After delegation, verify the returned artifact or behavior directly before treating the routed task as complete.

## Stop Conditions

- Keep work in the current agent when delegation provides no clear advantage.
- Do not delegate a single continuous trace or a task that lacks a bounded objective and a way to verify its result.
- Stop and seek clarification when ownership, authority, or the expected deliverable remains ambiguous after applying the six checks.
