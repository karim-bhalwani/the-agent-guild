---
name: core-guidance
description: "Shared policy for evidence grounding, assessment-versus-change authority, agent lifecycle, and session state. USE FOR: deciding what evidence a completion claim needs and read-only versus change boundaries. DO NOT USE FOR: domain implementation, data pipelines, or hook internals."
argument-hint: "[governance topic or rule reference]"
license: MIT
compatibility: "VS Code"
metadata:
  version: "2.0.4"
  updated: "31-December-2026"
  dependencies: []
---

# Core Guidance & Portable Shared Policy

This skill defines the shared, cross-model governance policy for all agents and skills in The Agent Guild (TAG) harness. It establishes portable standards that apply uniformly regardless of host model or platform.

## Policy Modules

- [Evidence Grounding & Direct Verification](references/evidence-grounding.md) - Rules for factual claims, fresh tool evidence, and verification without redundant self-reflection rituals.
- [Research Framing, Evidence Handoff, and Smallest Useful View](references/research-and-handoff.md) - Shared contract for current-state questions, phase handoffs, and selective structural views.
- [Assessment vs Change Authority](references/assessment-versus-change.md) - Scope boundaries distinguishing read-only diagnostic/audit tasks from explicit change execution.
- [Agent Lifecycle & Session State](references/agent-lifecycle.md) - Standard lifecycle stages, 3-strike escalation with the Strike 2 Premise Gate, session state persistence, and visible acceptance-test rules.
- [Migration & Modernization Guidance](references/migration-guidance.md) - Guidelines for prompt retirement, portable core architecture, and lean instruction design.
- [Cross-Session Continuation Contract](../context-engineer/references/continuation-contract.md) - Compact handoff format that avoids transcript-heavy session restarts.

If a referenced policy module cannot be read, do not infer its contents; apply the Core Invariants below as the complete policy and note the missing module in your output.

## Core Invariants

1. **Direct Evidence Over Narration**: Every status or completion claim must be grounded in fresh, direct tool output. Do not add boilerplate self-review passes or restate reasoning that produces no new information. Verification must consist of running a tool (test, build, diff, file read) and citing its output; reasoning needed to decide which tool to run is permitted.
2. **Read-Only Assessment**: Audits, reviews, and diagnostic queries must not modify any files unless the user explicitly requests a change.
3. **Visible Acceptance Tests**: Acceptance criteria live in the spec as `AC-*` IDs visible to every agent. Behavior changes follow `tdd-standards` Red → Green → Blue; never weaken, skip, or delete a test to reach Green, and never derive expected values from the code under test.
4. **Human Authority**: Automated pipelines stop at a pull request ready for review; merge and deployment authority belongs exclusively to humans.
5. **3-Strike Guardrail**: An attempt is one tool-backed action toward the same goal that fails to achieve it. On the third consecutive failure, stop, summarize each attempt and its error output, and present at least two concrete next-step options for the user to choose from.

## Definition of Done

- [ ] Status claims cite direct, fresh tool execution outputs.
- [ ] Read-only requests produce no file modifications.
- [ ] Changes are bounded to the explicit user request or approved specification.
- [ ] Security boundaries and `tdd-standards` anti-gaming rules are respected.

## Constraints

- Do not use this skill as a substitute for domain implementation, architecture, or hook-specific guidance.
- Stop when authority is unclear, a requested action crosses a human-controlled boundary, or required evidence cannot be gathered.
- Do not infer missing policy-module content; apply only the Core Invariants and disclose the missing module.
