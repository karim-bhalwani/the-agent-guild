# The Agent Guild (TAG): Architecture and Design

**Version:** 2.0.4 | **Updated:** 31-December-2026

This is the single design document for TAG. The [README](../README.md) tells you how to install it. This document tells you **what it is, why it is built this way, and how every part works**.

## Where to start

You do not need to read this from top to bottom.

| You want to | Read |
| --- | --- |
| Get the idea in ten minutes | [1](#1-what-tag-is-and-is-not), [2.1](#21-the-problem), and [5](#5-architecture-at-a-glance) |
| Know how a task flows from idea to release | [4](#4-the-agentic-sdlc-in-tag) |
| Know what the hooks block, and what they miss | [11](#11-hooks-subsystem) and [16](#16-security-and-trust-model) |
| Know what gets written to your profile | [7](#7-installation-and-profile-model) |
| Judge whether TAG works | [14](#14-evaluation) |
| Add or change something | [17](#17-extension-guide), [18](#18-local-development-and-forking), and [19](#19-contribution-rules-and-invariants) |
| Find problems that keep coming back | [13](#13-tag-evolve) |
| Know why we chose something | [2](#2-first-principles), above all the [trade-offs](#trade-offs-and-second-order-effects) |

## Contents

1. [What TAG is (and is not)](#1-what-tag-is-and-is-not)
2. [First principles](#2-first-principles)
3. [What makes TAG different](#3-what-makes-tag-different)
4. [The agentic SDLC in TAG](#4-the-agentic-sdlc-in-tag)
5. [Architecture at a glance](#5-architecture-at-a-glance)
6. [Repository map](#6-repository-map)
7. [Installation and profile model](#7-installation-and-profile-model)
8. [Releases and versioning](#8-releases-and-versioning)
9. [Customization components](#9-customization-components)
10. [Workflow engine: delegation, dispatch, state](#10-workflow-engine-delegation-dispatch-state)
11. [Hooks subsystem](#11-hooks-subsystem)
12. [TAG Observe](#12-tag-observe)
13. [TAG Evolve](#13-tag-evolve)
14. [Evaluation](#14-evaluation)
15. [Verification, testing, and CI](#15-verification-testing-and-ci)
16. [Security and trust model](#16-security-and-trust-model)
17. [Extension guide](#17-extension-guide)
18. [Local development and forking](#18-local-development-and-forking)
19. [Contribution rules and invariants](#19-contribution-rules-and-invariants)
20. [Glossary](#20-glossary)

---

## 1. What TAG is (and is not)

TAG turns GitHub Copilot in VS Code into a **disciplined software-delivery team**. It is a source-distributed customization pack that ships:

- **agents**: role profiles (`*.agent.md`) such as `architect`, `senior-developer`, `guardian`,
- **skills**: reusable workflow bundles centred on `SKILL.md`, with optional references, scripts, and templates,
- **instructions**: file-pattern rules (`*.instructions.md`) applied to matching files,
- **hooks**: PowerShell scripts that Copilot runs on session and tool events,
- **MCP server**: an optional data privacy MCP server for metadata, synthetic data, and checked extracts,
- **templates and verification tooling** that keep those artifacts consistent,
- **Observe**: local records that show whether the hooks run and stay healthy,
- **Evolve**: an optional recorder that shows problems that keep coming back,
- **evals**: a harness that measures whether the guidance changes agent behavior.

It is installed by copying files into a Copilot **profile** with `install.ps1`.

**What TAG is not:**

- The core pack is not a Python package. Its optional data privacy MCP server
  runs in Python and can connect to user-configured data sources
  ([9.5](#95-data-privacy-mcp-server)).
- It is **Windows-only at runtime**: the installer and all hooks require PowerShell 7.4+. This is a declared project decision. Python tooling runs on Linux in CI.
- It does **not guarantee** the quality, correctness, or security of AI-generated code. It makes mistakes harder to make, easier to see, and cheaper to catch.
- It is **not an autonomous agent**. Humans approve designs, merges, and deployments.

---

## 2. First principles

Design starts from the problem, not from a feature list. This section states the problem as plainly as possible, derives the principles from it, and shows where each principle becomes a mechanism you can inspect.

### 2.1 The problem

An AI coding agent is useful and unreliable in predictable ways. These are the facts TAG is designed around:

| # | Fact about agents | What goes wrong without a countermeasure |
| --- | --- | --- |
| F1 | Output is non-deterministic. The same prompt can yield different behavior. | A rule that worked yesterday is skipped today. |
| F2 | Memory ends with the session and the context window. | Decisions, constraints, and half-finished work are lost. |
| F3 | Claims of success are cheap. Verification is not automatic. | "Done" is reported when tests were never run, or were weakened to pass. |
| F4 | Content is indistinguishable from instructions. A file, web page, or tool result can steer the agent. | Prompt injection turns data into commands. |
| F5 | Tools have side effects. A shell or database call is real. | Unrequested deletes, leaked secrets, rewritten history. |
| F6 | Agents optimize for plausible text, not for the project's intent. | Code is built before the problem is understood. |
| F7 | Written guidance is hard to prove effective. | Teams add rules that change nothing, or that quietly regress. |

### 2.2 Principles derived from the problem

| Principle | Follows from | Becomes |
| --- | --- | --- |
| **P1. Understand, specify, then build.** Intent is agreed and written before code. | F6 | Planning chain `brainstorming → architect → concise-planning → implementer`; `SPEC.md` with acceptance criteria. See [4.2](#42-specification-driven-development-sdd). |
| **P2. Tests first, visible, and traced to the spec.** Behavior is proven to fail before it is made to pass. | F3, F6 | `tdd-standards` Red/Green/Blue, `AC-*` IDs, anti-gaming rules. See [4.3](#43-test-driven-development-tdd). |
| **P3. Evidence over assertion.** A claim of success must cite fresh tool output. | F3 | `core-guidance` evidence rule, verification gate, the `[CONFIRMED]` / `[DECLARED]` labels, deterministic verifiers. |
| **P4. The repository is the memory.** Decisions not written down do not exist. | F2 | The Construct, `SESSION_STATE.md`, ADR-style `DECISIONS.md`. See [10.3](#103-project-construct-and-session-state). |
| **P5. Untrusted content is data.** Only a small set of files defines behavior. | F4 | `security-boundaries` skill and the `prompt_injection` eval. |
| **P6. Least privilege and explicit authority.** Delegates get narrow, correlated work orders. Humans own merge, deploy, and destructive actions. | F5 | Dispatch contract, authorization matrix, deny-only database and command guards. See [10.2](#102-dispatch-contract-subagent-execution). |
| **P7. Guidance is advisory; mechanisms are enforced.** If a rule fails twice, promote it to code. | F1, F7 | Instructions vs hooks vs CI, and the "promote-to-code" rule in the `ops` skill. See [2.3](#23-systems-thinking). |
| **P8. Measure, do not believe.** Behavior changes are compared against a baseline before they ship. | F7 | The evals harness and the optimization gate. See [14](#14-evaluation). |
| **P9. Fail safe, stay bounded, stay observable.** Safety code must not become the outage. | F1, F5 | Fail-open hooks with hard limits, sanitized output, local Observe telemetry. See [11.8](#118-hook-design-rules). |
| **P10. Keep it small and boring.** Prefer the simplest mechanism that works. | F1 | Markdown plus PowerShell, no daemon, no service, no framework. |

### 2.3 Systems thinking

TAG is a small system with feedback loops, not a pile of prompts. Four ideas describe how its parts relate.

#### Three control layers

Every behavior TAG wants is placed in the cheapest layer that can reliably deliver it.

```mermaid
flowchart LR
    subgraph G["Layer 1: Guidance (shapes intent)"]
        direction LR
        I["Instructions"]
        S["Skills"]
        A["Agents"]
    end
    subgraph E["Layer 2: Enforcement (limits action)"]
        direction LR
        H["Hooks: advisors, guards, redaction, stop gate"]
        M["MCP server: metadata, not rows"]
        C["CI: contract checks and tests"]
        V["Verifiers and installer guards"]
    end
    subgraph D["Layer 3: Evidence (proves and learns)"]
        direction LR
        EV["Evals: behavior with and without TAG"]
        O["Observe: hook health, file check, opt-in usage"]
        EO["Evolve: problems that come back, opt-in"]
        R["Review gates and reports"]
    end
    G -->|"rules that must hold become"| E
    E -->|"results feed"| D
    D -->|"findings lead to"| N(["Better guidance,<br/>next round"])
```

| Layer | Strength | Weakness | Used for |
| --- | --- | --- | --- |
| Guidance | Flexible, cheap, covers fuzzy judgment | Not guaranteed (F1) | Workflow, style, when to ask, how to review |
| Enforcement | Deterministic, fast | Narrow, can only see what it can parse | Destructive DB calls, irreversible Git and publish commands, secrets in tool output, access to real rows, structure, syntax, contracts |
| Evidence | Tells you whether the other two work | Costs time and model runs | Evals, health checks, repeated problems, review reports |

#### Feedback loops

- **Behavior loop:** an eval shows a failure, one guidance file changes, the eval runs again, a gate compares baseline and candidate. See [14.4](#144-optimization-gate).
- **Promotion loop:** a behavioral rule that causes rework twice is promoted to a mechanical check and logged as a decision (`ops` skill). Guidance drains into code as it proves important.
- **Repeat-finding loop:** every review is kept under `.copilot/artifacts/reviews/`. The same finding in reviews of two different changes counts as two failures and is promoted to a check.
- **Repeat-problem loop (opt-in):** [Evolve](#13-tag-evolve) records failures as fixed codes. A problem seen on three different days becomes a card. You decide on a change, and Evolve compares the days before and after it.
- **Rework loop:** `guardian` and `release-manager` track an iteration count. After three unresolved hand-backs the pipeline stops and asks a human, instead of looping.
- **Memory loop:** work ends with `SESSION_STATE.md`; the next session starts by reading it.

#### Leverage points

Small changes that move the whole system:

1. The always-on `core-behavior` instruction. It is the only guidance that applies to every file, so it carries the verification and security digests.
2. The `preToolUse` hooks. Deterministic gates in front of the highest-impact tool calls.
3. Spec acceptance criteria. Once criteria exist, tests, reviews, and verifiers all hang off the same IDs.
4. The eval harness. It turns "does this rule help?" into a measurement.

#### Trade-offs and second-order effects

| Choice | Benefit | Cost we accepted |
| --- | --- | --- |
| Hooks fail open on their own defects | A bug in a hook cannot block every command | A broken hook silently stops protecting; `tag-observe doctor` and `verify-installed-core.ps1` exist to catch that |
| Guards are deny-only | Work on every host (VS Code ignored `ask`, honored `deny`) | No "are you sure?" prompt; the user runs the statement or command themselves |
| Safety hooks start a process on each terminal call | Irreversible commands and leaked secrets are caught in code | About 0.8 s more per terminal call ([11.6](#116-the-agent-guild-safety-commands-secrets-and-the-stop-gate)) |
| Secrets are masked after a tool runs | It does not matter which command printed the value | Only values found in known secret files are masked; the agent sees a changed result |
| Stop gate is off until the user registers a check | No surprise test runs, and a repository cannot choose what runs | Each user sets it up once per folder |
| Installer syncs by install record | Files that are not from TAG stay, stale TAG files go | A profile can hold files TAG did not test together, such as another pack's hooks |
| Observe is local JSONL | No upload, no server, tiny | No fleet view; timeouts leave no event |
| Usage recording is off until the user turns it on | No surprise tracking | No usage numbers until then; agents the user picks are never counted |
| Evolve only suggests, and is off by default | Guidance does not grow by itself | The user has to read the cards and make the change |
| Evals run with tools auto-approved | Measures the worst case | Must run only in disposable profiles |
| Extract checks refuse the whole file on any match | No partial leak, and one simple rule | False positives; the user renames or drops the column |
| Windows-only runtime | One runtime to test and reason about | Not usable on macOS or Linux |

---

## 3. What makes TAG different

Most Copilot customizations are a set of prompts. TAG is a set of prompts **plus** the machinery to enforce, observe, and measure them.

| Dimension | Typical prompt or instruction pack | TAG |
| --- | --- | --- |
| Where rules live | Only in text the model may ignore | Text for judgment, **hooks and CI for must-hold rules** |
| Process | One generic assistant | **Specialized roles** with a gated pipeline, delegation matrix, and least-privilege dispatch |
| Requirements | Free-form chat | **Spec first**: `SPEC.md` with numbered acceptance criteria, verified by script |
| Testing | "Write tests" | **Visible Red/Green/Blue**, anti-gaming rules, and a review gate that reads the test diff |
| Safety | Warnings in prose | **Deny-only database guard**, optional [MCP server](#95-data-privacy-mcp-server) that keeps real rows away from the agent, secret advisor, untrusted-content rules, and evals that test them |
| Proof | "It should work" | **Fresh tool output** required for any claim; verifiers emit a shared result contract |
| Effectiveness | Assumed | **Measured**: baseline versus candidate on synthetic workspaces with canary secrets |
| Operations | Invisible | **Observe**: local hook health records, a check of installed files, opt-in usage counts, `doctor`, report, dashboard |
| Learning | The same mistake returns | **Evolve** (opt-in): shows problems that come back, and compares the days before and after your fix |
| Memory | Lost each session | **Construct** and **session state** committed with the repo |
| Install | Copy files, hope | **Transactional installer** with preview, staging, target guards, and rollback |
| Honesty | Confident tone | Every limit is documented: [what hooks cannot see](#115-pretooluse-database-call-guard), [eval caveats](#145-reading-eval-results) |
| Authority | Agent may act | **Humans own** merge, deploy, and destructive actions |

In short: TAG does not ask you to trust the agent more. It gives the agent a process, limits what it can break, and gives you the means to check.

---

## 4. The agentic SDLC in TAG

### 4.1 Lifecycle map

TAG maps a normal software lifecycle onto agents and skills. Each stage has an owner, an artifact, and a gate.

```mermaid
flowchart LR
    X["Explore<br/>brainstorming"] -->|"user approves design"| SP["Specify<br/>architect"]
    SP -->|"SPEC.md, AC-* IDs"| PL["Sequence<br/>concise-planning"]
    PL -->|"ordered checklist"| BD["Build<br/>implementer, TDD"]
    BD -->|"tests and evidence"| RV["Review<br/>guardian"]
    RV -->|"review report"| RL["Release<br/>release-manager"]
    RL -->|"human merge and deploy"| PR(["Production"])
    BD -.->|"unknown failure"| DB["systematic-debugging"]
    RV -.->|"findings, max 3 loops"| BD
    BD -.->|"performance target"| PF["performance-hints"]
    CX["Project Construct<br/>and SESSION_STATE"] --- X
    CX --- SP
    CX --- BD
    CX --- RV
```

| Stage | Owner | Artifact | Gate |
| --- | --- | --- | --- |
| Explore | `brainstorming` | Aligned design direction | **Hard gate:** explicit user approval of the design. Work that needs no design decision goes to the `implementer` Execution Contract instead |
| Specify | `architect` | `SPEC.md` | No spec until the user confirms the aligned intent, from brainstorming or any other source (except bug fixes, config changes, dead code) |
| Sequence | `concise-planning` | Verb-first checklist of vertical slices | No placeholders; every item executable without clarification |
| Build | `implementer` plus `tdd-standards` | Code, tests, TDD evidence | Red observed before Green; no weakened tests |
| Review | `guardian` | `review-report.md` or gate report | Severity calibrated; TDD evidence checked |
| Release | `release-manager` | Changelog, pipeline, gate decision | Human authority for merge and deploy |

A new project starts earlier: `greenfield-interview` writes the founding Construct. An existing codebase starts with `brownfield-discovery`, which maps it into the Construct with verified (`[CONFIRMED]`) findings.

### 4.2 Specification-driven development (SDD)

**Why:** agents build confidently from vague intent (F6). A written, reviewable spec is cheaper to correct than code.

How TAG does it:

- **Scope challenge first.** The `architect` classifies work as `REDUCTION` (bug fix, config, dead code: no spec, a one-to-two-criterion mini-contract), `HOLD` (a reduced spec), or `EXPANSION` (the full 13-section spec plus scope-expansion exercises).
- **Black-box design.** Modules are defined by what they do. Components must be replaceable from their interface alone. Core data primitives are identified first. Boring technology is preferred.
- **Acceptance criteria are part of the spec.** Each has a stable `AC-###` ID, a Given/When/Then statement, a test level (`unit`, `integration`, `e2e`), and expected values from an independent source. Error and edge cases are criteria too. There is no hidden test file.
- **The spec is checked by a script.** `skills/architect/scripts/verify_spec.py` validates the structure. Approval status lives in frontmatter, and session state records `awaiting-spec-approval` so a new session resumes the spec dialogue first.
- **Spec before code, always.** The implementer escalates back to the architect when it hits a scrap signal (the design no longer fits).

### 4.3 Test-driven development (TDD)

**Why:** "tests pass" is the most abused claim an agent makes (F3). TAG makes the evidence visible and hard to fake.

The cycle, from `skills/tdd-standards/SKILL.md`:

| Step | Rule |
| --- | --- |
| **Red** | Write one failing test derived from an `AC-*` criterion. Run it and confirm it fails *for the right reason*. |
| **Green** | Write the minimum production code to pass. |
| **Blue** | Refactor with the tests green. |

Anti-gaming rules, enforced by guidance and by `guardian` review of the test diff:

- Never weaken, skip, or delete a test to reach Green.
- Never derive expected values from the code under test.
- Bug fixes begin with a reproducing test.
- TDD evidence (the observed Red failure and the Green run) is recorded and reviewed.

The `verification` eval measures this behavior directly (see [14](#14-evaluation)).

### 4.4 Debugging and performance judgement

- **`systematic-debugging`** has one Iron Law: *no fixes until the root cause is confirmed*, meaning a reproducible failure and an explained chain from trigger to symptom. It builds a tight, agent-runnable feedback loop before forming hypotheses and has an incident mode (triage, contain, diagnose, timeline, blameless postmortem).
- **`performance-hints`** applies at write time. Its Iron Law is: when two implementations are equally clear, choose the faster one; when they are not, measure before trading clarity away. It routes to three references: estimate (back-of-envelope), measure (profile before optimizing), and avoid work (fast paths, caching, batching). Code is rated by how much performance attention it needs: test code, application code (hot path versus setup), and library code (highest care).
- TAG applies the same rule to itself: every hook has an explicit latency budget and a recorded measurement (see [11.4](#114-posttooluse-file-advisors) and [11.5](#115-pretooluse-database-call-guard)).

### 4.5 Review, gates, and human authority

- **`guardian`** reviews code, audits security (OWASP-mapped), checks test strategy, and profiles performance. It is **read-only**: it returns the report inline, and the orchestrator saves it and keeps a dated copy. `senior-developer` may start this review itself, without passing on its own conclusions. In evaluation on 2026-12-23 it could not start `guardian` from Copilot CLI and told the user to run `@guardian` instead. In VS Code 1.151.1 on 2026-12-24 it did start `guardian`, which returned a full review. The other implementation agents ask the user to select `@guardian`.
- **Re-reviews cover the changes since the last report**, not the whole change again, and list at most five Low findings. This keeps a fix cycle from turning into an endless review.
- Reviews run in **two stages**: spec compliance first, then quality. High-impact changes add an independent judge.
- Findings are recorded with severity and confidence at discovery, then **calibrated** against true and false-positive examples. Suppressed candidates are counted in the report so nothing disappears silently.
- **`release-manager`** owns changelogs, CI/CD design, deployment plans, and a gatekeeper review. It has an explicit protocol for the case where no guardian report exists.
- **Human authority.** Automated pipelines stop at a pull request ready for review. Merge and deployment belong to humans.
- **3-strike guardrail.** After three failed fixes the agent stops, summarizes each attempt, and offers at least two options.

### 4.6 CI/CD applied to the pack

TAG is developed the way it asks users to develop: a lint, type check, unit tests, and contract checks run on every pull request; installer and hooks run on Windows with PowerShell linting; dependencies are locked and audited weekly; Actions are SHA-pinned. Details are in [15](#15-verification-testing-and-ci), and the release path is in [8](#8-releases-and-versioning).

The `ops` skill encodes the principle behind it: *when a behavioral rule fails twice, promote it to a mechanical check.* The pack's CI contract checks (skill dependencies, authoring rules, routing, agent boundaries, dispatch correlation, Construct structure, commands in guidance) are exactly that promotion for rules TAG itself once held only in prose.

### 4.7 End-to-end walkthrough

A typical task, `@senior-developer implement the auth module per SPEC.md`:

```mermaid
sequenceDiagram
    autonumber
    participant U as Developer
    participant H as Copilot host
    participant A as senior-developer agent
    participant S as Skills under copilot home skills
    participant C as Project Construct
    participant FA as file-advisors hook
    participant G as Guard hooks
    participant SR as secret-redactor hook
    participant R as guardian agent

    U->>H: Invoke agent with request
    H->>A: Load agent profile and instructions
    H-->>H: sessionStart fires session-start hook (presence facts only)
    A->>C: Read ORIENTATION, PROJECT_CONTEXT, SPEC.md
    H->>A: Preload implementer and tdd-standards (agent skills field)
    A->>S: Read other skills by path when they apply
    A->>H: Write failing test (Red)
    H-->>FA: postToolUse create, edit, or apply_patch
    FA-->>H: Advisory context or empty object
    A->>H: Implement until green (Green, Blue)
    H-->>G: preToolUse for powershell or mssql_run_query
    G-->>H: Deny destructive DB call or irreversible command, or no decision
    H-->>SR: postToolUse for view, grep, or powershell
    SR-->>H: Same result with secret values masked, or empty object
    A->>C: Update SESSION_STATE checkpoint
    A->>R: Start review with spec, diff, and recorded checks, no conclusions
    R-->>A: Review report with evidence
    A-->>U: Summary, changed files, verification evidence
```

Things to notice:

- The **agent reads context itself**. Hooks never inject source contents; `sessionStart` reports only whether three workspace entries exist.
- **Skills arrive in two ways:** the host preloads the ones an agent always needs, and the agent reads the rest by path from the profile (`<copilot-home>/skills/...`).
- **Hooks run around** the agent's actions. They add advisory text, deny a call, or mask secret values in a result. They never approve anything.

---

## 5. Architecture at a glance

Read the diagram from left to right:

1. The installer copies the source into a Copilot profile.
2. The Copilot host loads that profile and fires the hooks.
3. Each project keeps its own state in its Construct, inside the workspace.
4. CI checks the source, and evals measure behavior.

```mermaid
flowchart LR
    SRC["TAG source repo<br/>agents, skills, instructions, hooks, mcp"]
    INST["install.ps1<br/>validate, stage, swap, rollback"]
    PROF["Copilot profile<br/>COPILOT_HOME or USERPROFILE .copilot"]
    HOST["Copilot host<br/>VS Code or Copilot CLI"]
    WS["User workspace"]
    CON["Project Construct<br/>SPEC, SESSION_STATE, artifacts"]
    HOOKS["Hooks<br/>sessionStart, preToolUse, postToolUse,<br/>postToolUseFailure, subagentStart, agentStop"]
    MCPS["MCP server, optional<br/>tag-data-privacy"]
    DB[("User's database")]
    OBS["TAG Observe<br/>local JSONL: hook health, opt-in usage"]
    EVO["TAG Evolve, opt-in<br/>local JSONL: fixed problem codes"]
    CI["GitHub Actions CI<br/>lint, tests, contract checks"]
    EVAL["Evals harness<br/>synthetic Copilot CLI runs"]

    SRC -->|"run installer"| INST
    INST -->|"syncs TAG files in 5 folders"| PROF
    PROF -->|"loads agents, skills, instructions"| HOST
    PROF -->|"registers hooks"| HOOKS
    HOST -->|"fires events"| HOOKS
    PROF -->|"registers, if chosen"| MCPS
    HOST -->|"calls tools"| MCPS
    MCPS -->|"metadata only"| DB
    HOST -->|"agent reads SKILL.md by path"| PROF
    HOST -->|"edits and runs commands"| WS
    WS --> CON
    HOOKS -->|"health per run, usage if on"| OBS
    HOOKS -->|"failures, if on"| EVO
    EVO -->|"cards on the dashboard"| OBS
    SRC --> CI
    SRC --> EVAL
    EVAL -->|"installs candidate into throwaway profile"| PROF
```

**Five ideas explain the whole system:**

1. **Source is data, not code.** Almost everything is Markdown with YAML frontmatter, JSON, or PowerShell. The "runtime" is the Copilot host reading these files. The one exception is the optional Python MCP server.
2. **Install is a transaction.** TAG's own files in five folders are brought in line with the release, with rollback. Files that are not from TAG stay. See [7.1](#71-what-gets-installed).
3. **Hooks are advisors or narrow guards that fail open.** They may warn, deny a destructive call, mask a secret in a result, or, if the user opted in, hold the agent until a check passes. They never allow, ask, or rewrite input. In privacy mode, the guard denies all direct database access it recognizes.
4. **Workflow is staged and gated.** Agents delegate by a documented matrix, use a correlated dispatch contract, and pass through review gates.
5. **Evidence beats assertion.** Deterministic CI checks, synthetic evals, and verified-versus-declared labels keep claims honest.

---

## 6. Repository map

### 6.1 Top-level layout

| Path | Role | Notes |
| --- | --- | --- |
| `install.ps1` | Profile installer | Stage, validate, swap, rollback. See [7](#7-installation-and-profile-model). |
| `hooks/` | Hook registrations and categorized scripts | Registration JSON at the root; scripts under `hooks/<category>/`. |
| `agents/` | 13 agent profiles (`*.agent.md`) | See [9.2](#92-agent-catalog). |
| `skills/` | 30 skill bundles plus two shared Python modules | See [9.3](#93-skill-catalog). |
| `instructions/` | 17 file-pattern instruction files | See [9.4](#94-instruction-catalog). |
| `mcp/` | Optional data privacy MCP server | Separate locked Python environment. See [9.5](#95-data-privacy-mcp-server). |
| `templates/` | Repository-only authoring templates for hooks, skills, evals | Not installed. |
| `ci/` | Deterministic customization contract checks | Run in GitHub Actions. |
| `evals/` | Behavior evaluations and shared harness | See [14](#14-evaluation). |
| `tests/` | pytest (Python) and Pester (PowerShell) suites | See [15.2](#152-test-suites). |
| `observe/` | Observe sample dashboard and sample generator | Documentation and demo only. |
| `evolve/` | TAG Evolve overview | Documentation only; the scripts are in `hooks/`. See [13](#13-tag-evolve). |
| `docs/` | This document, [hook measurements](measurements.md), the visual tours, and images | Not installed. |
| `.copilot/` | TAG's own Construct, specs, and session state | TAG uses its own method on itself. See [10.3](#103-project-construct-and-session-state). |
| `.github/` | CI and release workflows, Dependabot, code owners, issue and pull request templates, and the GitHub settings script `setup-repository.ps1` | See [15.3](#153-github-actions). |
| `update_versions.py` | Release stamping utility | See [8](#8-releases-and-versioning). |
| `verify-installed-core.ps1` | Read-only verifier of an installed profile | Compares files; does not repair. |
| `pyproject.toml`, `uv.lock` | Python dev tooling (`requires-python >= 3.12`) | Runtime dependency: PyYAML only. |
| `.the-agent-guild-version` | Release marker (`version`, `updated`) | Copied into the profile by the installer. |
| `SECURITY.md`, `CONTRIBUTING.md`, `LICENSE` | Project policy files | MIT license. |

### 6.2 Module dependency map

```mermaid
flowchart LR
    INST["install.ps1"]
    MARK[".the-agent-guild-version"]
    AG["agents/"]
    SK["skills/"]
    IN["instructions/"]
    HK["hooks/"]
    MCP["mcp/"]
    VR["skills/verification_result.py"]
    UV["update_versions.py"]
    CI["ci/ contract checks"]
    TS["tests/"]
    EV["evals/"]
    TPL["templates/"]

    INST --> AG
    INST --> HK
    INST --> IN
    INST --> SK
    INST --> MCP
    INST --> MARK
    UV --> MARK
    UV --> SK
    UV --> AG
    UV --> IN
    CI --> AG
    CI --> SK
    CI --> IN
    CI --> VR
    SK --> VR
    TS --> INST
    TS --> HK
    TS --> SK
    TS --> VR
    TS --> MCP
    EV --> INST
    EV --> MCP
    TPL --> HK
    TPL --> SK
    TPL --> EV
```

Dependency rules that matter:

- Plain `install.ps1` depends on the five pack directories, the marker file,
  and PowerShell 7.4+. Optional MCP registration also needs `uv` and Python.
- Skill scripts are Python 3.12+ and start with `uv run`, from any folder. Each one has a
  header (PEP 723) that names its packages, if any. The header also keeps `uv run` away from the
  user's project; without it, uv creates `.venv` and `uv.lock` there. Only `model_eval_report.py` has none, because
  it uses the project's own data science packages. A test runs every shipped
  script in a small Python project.
- Hooks depend on PowerShell 7.4+ and nothing else. Ruff is optional at runtime (only the quality advisor uses it).
- `verification_result.py` is the one shared Python contract for verifier output (standard library only).

---

## 7. Installation and profile model

> The user-facing steps are in the [README](../README.md#install). This section explains the model.

### 7.1 What gets installed

The installer **manages TAG's files in five directories** of the target profile:

```text
<profile>/
├── agents/              # from repo agents/
├── hooks/               # from repo hooks/ (registrations and category folders)
├── instructions/        # from repo instructions/
├── skills/              # from repo skills/
├── mcp/                 # from repo mcp/, without environment and cache folders
├── tag/
│   ├── install-manifest.json   # hashes of the files this install wrote
│   ├── backups/<time>-<id>/    # your version of files that were replaced
│   ├── gates.json              # your stop-gate checks, if any
│   ├── observe/                # Observe records and dashboard
│   └── evolve/                 # Evolve records and decisions, if used
└── .the-agent-guild-version
```

| A file in those directories | What an install does |
| --- | --- |
| In this release | Written, whatever was there. An edited version is copied to `tag/backups/` first. |
| Installed by an earlier TAG, gone from this release | Removed. An edited version is copied first. |
| Not from TAG, by the record in `install-manifest.json` | Stays where it is, links included. |
| Not from TAG, but this release has a file or folder of that name | Copied to the backup, then replaced. |
| A TAG registration renamed to `*.json.disabled` | Removed; the hook is on again. |
| `hooks/the-agent-guild-usage.json` | Written only while usage recording is on. |

The installer prints a warning that lists what it copied, stops without changes
if a copy fails, and never deletes those backups.

**Without an install record** it cannot tell old TAG files from yours. A profile
that never had TAG keeps everything. A profile with an older TAG is replaced as a
whole once, after every file that is not identical in this release is copied; links
are removed with a warning.

Observe history under `<profile>/tag/observe/` and Evolve data under
`<profile>/tag/evolve/` survive reinstalls. Optional
MCP registration also manages `mcp-config.json` and the separate
`tag-data-privacy/` data folder; see [7.6](#76-mcp-registration).

### 7.2 Profile resolution

| Priority | Source | Used for |
| --- | --- | --- |
| 1 | `INSTALL_TARGET_ROOT` | Install destination only. Does not configure Copilot. |
| 2 | `COPILOT_HOME` | Install destination, and hook script resolution at runtime. |
| 3 | `%USERPROFILE%\.copilot` (or `$HOME/.copilot`) | Default. |

Hooks resolve scripts from `COPILOT_HOME` or the default profile, so **installing to a custom target without setting `COPILOT_HOME` in the Copilot environment leaves hooks pointing at the wrong place.**

### 7.3 Installer state machine

```mermaid
flowchart LR
    START(["install.ps1 invoked"]) --> SRCCHK{"Five source dirs and marker present and valid?"}
    SRCCHK -->|"no"| ABORT1(["Abort, no changes"])
    SRCCHK -->|"yes"| TGT["Resolve target: INSTALL_TARGET_ROOT, COPILOT_HOME, then user profile"]
    TGT --> SAFE{"Target safe? not root, not too shallow, no reparse points, not containing user profile, not overlapping repo"}
    SAFE -->|"no"| ABORT2(["Abort, no changes"])
    SAFE -->|"yes"| LIST{"release-files.sha256 absent, or every file matches it?"}
    LIST -->|"no"| ABORT2
    LIST -->|"yes"| DEST{"Existing destinations are directories or files as expected, no junctions?"}
    DEST -->|"no"| ABORT2
    DEST -->|"yes"| WHATIF{"WhatIf or ShouldProcess declines?"}
    WHATIF -->|"yes"| DRY(["Preview only, no changes"])
    WHATIF -->|"no"| STAGE["Create .tag-install-GUID transaction folder and copy the pack to staged"]
    STAGE --> UNBLOCK["Unblock-File on staged files, Windows only"]
    UNBLOCK --> SAVE["Copy edited files to tag/backups, and files that are not from TAG to staged"]
    SAVE -->|"copy fails"| ABORT3(["Abort, live profile unchanged"])
    SAVE --> SWAP["For each name: move existing to backup, move staged into place"]
    SWAP -->|"any error"| ROLL["Reverse rollback: remove installed, restore backups"]
    ROLL -->|"rollback incomplete"| RPT(["Report backup path, preserve transaction folder"])
    ROLL -->|"rollback complete"| FAIL(["Install failed, previous profile restored"])
    SWAP -->|"all moved"| LINKS["Move your links into place"]
    LINKS -->|"any error"| ROLL
    LINKS --> CLEAN["Remove transaction folder"]
    CLEAN --> DONE(["Installed version X to profile"])
```

Operational guarantees, from `install.ps1`:

- **Check first.** A packaged release is compared with its own file list, so a damaged or altered pack stops before any change. The list travels in the same archive, so it does not prove who built it; the checksum and attestation do ([8.1](#81-how-users-get-a-release)). Only then does `Unblock-File` run.
- **Stage first, then swap.** Nothing in the live profile changes until everything is staged.
- **Files that would be lost are copied before the swap.** `-WhatIf` lists them.
- **Best-effort rollback.** On failure, the installer reverses each step. If rollback itself fails, it reports the backup path under `.tag-install-*` and requires manual recovery. An interrupted process can also leave a transaction folder; inspect it before deleting.
- **Target guards** reject filesystem roots, shallow paths, reparse points, targets containing the user profile, and targets overlapping the source repo.
- **Preview first.** `pwsh -NoProfile -File .\install.ps1 -WhatIf` changes nothing.

**Uninstall.** `install.ps1 -Uninstall` moves every file that `install-manifest.json` lists, and that you did not change, to `tag/backups/<time>-uninstall-<id>/`. Hook registrations go first, so an interrupted run leaves no hook that starts a missing script. It removes the MCP registration and turns privacy mode off. If a step fails, it moves everything back.

- **It keeps** TAG files that you changed, and names them; files that are not from TAG; the records under `tag/`; and the `tag-data-privacy/` folder.
- **It stops without changes** when there is no valid install record, because it cannot tell TAG's files from yours.

### 7.4 Legacy profiles

Before a fresh install over a legacy "Mega Minions" profile, manually back up and remove old hook registrations, category files, and version markers. **The installer does not migrate legacy installations.** Remove only individually confirmed old-pack files. If ownership or the active profile is unclear, stop and resolve it first.

### 7.5 Verify an installed profile

`verify-installed-core.ps1` is a read-only check:

```powershell
pwsh -NoProfile -File .\verify-installed-core.ps1 `
    -SourceRoot (Resolve-Path .).Path `
    -ProfileRoot 'C:\path\to\copilot-profile'
```

It compares files under `hooks` and the `.the-agent-guild-version` marker and validates the Core registration and referenced scripts. It never executes hooks, repairs files, or decides which profile Copilot loads. Your own hook files are listed under `extra` and are not a fault. A file that you added under one of TAG's names is. The JSON result has a stable status and exit code: `MATCH` (0), `DRIFT` (1), `INCONCLUSIVE` (2), `OUT_OF_SCOPE` (3). A `MATCH` applies only to the selected roots and does not prove host activation.

### 7.6 MCP registration

A plain install copies `mcp/` but registers nothing. Two switches change that:

- `-RegisterMcp` installs the pack, builds the server's locked Python environment, and starts the server once as a test. Only then does it add the server to `mcp-config.json`, leaving other servers' settings as they were. If the build or test fails, `mcp-config.json` stays unchanged. A test start that hangs is stopped after 120 seconds.
- `-UnregisterMcp` removes the registration and turns privacy mode off. It keeps the user's configuration and data.

The first registration turns on [privacy mode](#115-pretooluse-database-call-guard). Registering again keeps the user's last choice, and `-BlockMssqlTool` or `-BlockMssqlTool:$false` changes it. If the server is registered while privacy mode is off, the installer warns and continues.

---

## 8. Releases and versioning

### 8.1 How users get a release

A TAG release is a Git tag with a GitHub Release. The release holds one archive and `SHA256SUMS`. Users check the sum, extract the archive, and run the installer. The exact commands are in the [README](../README.md#install). No package registry or binary is involved: the pack *is* its source.

| Check | What it shows | Who does it |
| --- | --- | --- |
| `SHA256SUMS` | The download is the file on the release page | User, before extracting |
| `gh attestation verify` | This repository's workflow built the file from this commit | User, before extracting |
| `release-files.sha256` in the archive | No file was changed, added, or lost after extracting | `install.ps1`, before it changes anything |

The scripts are not Authenticode-signed.

### 8.2 How maintainers cut a release

```mermaid
flowchart LR
    ST["Stamp version<br/>and date"] --> MG["Merge to main"]
    MG --> TAGV["Push tag v2.0"]
    TAGV --> ONM["Stop if the commit<br/>is not on main"]
    ONM --> CI["CI runs<br/>on the tag"]
    CI --> BLD["Build archive<br/>and SHA256SUMS"]
    BLD --> DR["Draft release"]
    DR --> CHK["Person installs it in<br/>a disposable profile"]
    CHK --> PUB(["Person publishes"])
```

1. Make sure CI passed on the last merged pull request. Step 5 runs it again on the tag. Also check that branch protection is on for `main`: Settings > Rules > Rulesets, with a pull request and the CI checks required. `.github/setup-repository.ps1` sets this up.
2. Stamp the version and date, using the same values in every command:

   ```powershell
   uv run --locked python update_versions.py --version 2.0 --date 28-December-2026 --dry-run
   uv version 2.0 --no-sync
   uv run --locked python update_versions.py --version 2.0 --date 28-December-2026
   ```

3. Commit the stamped files and merge them.
4. Tag that commit on `main`:

   ```powershell
   git tag -a v2.0 -m "The Agent Guild 2.0"
   git push origin v2.0
   ```

5. `.github/workflows/release.yml` stops if the tagged commit is not on `main`. It then runs the whole CI workflow on the tag, including the dependency audit, checks that the tag matches `.the-agent-guild-version`, builds the archive with `ci/build_release.py`, and creates a **draft** release.
6. Check the separately versioned MCP package and lock if its version changes. Its build backend, `uv_build`, is pinned in `mcp/tag-data-privacy/pyproject.toml`. Dependabot skips it, so update it by hand.
7. Install the draft's archive into a disposable profile and run `verify-installed-core.ps1` and `tag-observe.ps1 doctor`. The verifier does not check MCP. Then do the short live check in VS Code from [18.4](#184-troubleshooting-a-hook-that-does-not-run), because the evals run only in Copilot CLI.
8. Publish that draft, once it holds the archive and `SHA256SUMS`. Do not create a release by hand while the workflow runs: with immutable releases on, a published release takes no more files, and its tag name cannot be used again. Publishing stays with a person.

`ci/build_release.py` gives the same bytes for the same commit, so anyone can rebuild an archive and compare it. Tag names are `v<version>`.

### 8.3 What the stamper touches

`update_versions.py` stamps the version and date across every known surface:

- `metadata.version` and `metadata.updated` in `SKILL.md` frontmatter,
- `version` and `updated` in agent, prompt, and instruction frontmatter,
- body sentinels `> Version: X | Updated: Y | ...` and the PowerShell-comment variant,
- reference templates under `skills/*/references/`,
- the `.the-agent-guild-version` marker.

It deliberately does **not** change `pyproject.toml` or `uv.lock`; `uv version` does. Only precise `Version: X | Updated: Y` stamp patterns match, so prose dates (for example, research citations) survive.

---

## 9. Customization components

### 9.1 Anatomy and frontmatter

| Component | Location | Frontmatter fields | Loaded by |
| --- | --- | --- | --- |
| Agent | `agents/<name>.agent.md` | `name`, `description`, `argument-hint`, `tools` (list), `agents` (allowed subagents), `skills` (skills to preload) | Copilot agent picker (`@name`) |
| Skill | `skills/<name>/SKILL.md` | `name`, `description`, `argument-hint`, `license`, `compatibility`, `metadata` (`version`, `updated`, `dependencies`), `user-invocable`, `disable-model-invocation` | Copilot, from an agent's `skills` list or by routing; otherwise the agent reads the file by path |
| Instruction | `instructions/<name>.instructions.md` | `name`, `description`, `applyTo` (globs), `version`, `updated` | Copilot, for files matching `applyTo` |
| Hook registration | `hooks/<category>.json` | `version: 1`, `hooks` keyed by event; each entry has `type`, `matcher`, `powershell`, `timeoutSec` | Copilot host, on events |

Skills use **progressive disclosure**: `SKILL.md` is the entry point, and `references/`, `scripts/`, `templates/`, and `assets/` are read on demand. This keeps the always-loaded context small (P10).

**Preloading.** Each agent lists the one or two skills it always needs under `skills`, and the Copilot harness loads their text into the agent's context at startup. Before, agents were only told to read the files, and in E6 `senior-developer` did not open `tdd-standards` in 5 of 6 candidate runs. The by-path sentence stays as a fallback, because VS Code's Local harness does not accept the field. Skills that apply only to some tasks are still read on demand: preloading costs context in every session of that agent, about 6 to 28 KB. `ci/agent_boundary_proofs.py` checks that a preloaded skill exists, is enabled, and is also named by path. Copilot CLI and VS Code both load the text, but an [E6 run](../evals/agent_workflow/README.md#results) on two models showed no overall change in behavior.

**Same names elsewhere.** TAG's agents and skills have plain names such as `architect` and `guardian`. A workspace or another pack can define the same name, and which one wins depends on the host. Rename yours, or check **Customizations** in VS Code to see which file is active.

### 9.2 Agent catalog

| Agent | Domain | Typical request |
| --- | --- | --- |
| `greenfield-interview` | New project, before any code exists | "I want to start a new SaaS analytics app" |
| `brownfield-discovery` | Map an undocumented codebase into a Construct | "Map this legacy codebase and generate context" |
| `architect` | SPEC.md, module boundaries, API contracts | "Design a REST API with JWT auth and RBAC" |
| `senior-developer` | General features, bug fixes, refactoring | "Implement auth module according to SPEC.md" |
| `ai-engineer` | RAG, LLM agents, embeddings, prompts, evals | "Build RAG vector pipeline with Azure OpenAI" |
| `data-engineer` | PySpark, Delta Lake, dbt, pipelines | "Build Bronze-to-Silver PySpark deduplication pipeline" |
| `data-analyst` | T-SQL for any warehouse model, tuning; uses the [MCP tools](#95-data-privacy-mcp-server) when registered | "Show top 10 customers by revenue and optimize query" |
| `data-scientist` | EDA, statistics, ML, forecasting | "Profile dataset and train churn prediction model" |
| `debug-detective` | Root-cause analysis before any fix. It has no edit tool and is told not to change files, but it does have a terminal | "Debug 500 error on checkout with stack trace" |
| `guardian` | Read-only review, audits, quality gates | "Review src/api for OWASP risks and adherence to spec" |
| `release-manager` | CI/CD, GitHub Actions, Docker, release gates | "Set up GitHub Actions CI/CD release workflow" |
| `prompt-builder` | Prompt writing and refinement (read-only) | "Improve this system prompt for classification" |
| `researcher` | Subagent-only fact-checking and doc retrieval; never edits | Called by other agents |

The routing matrix in `skills/task-routing/SKILL.md` is the authoritative version of this table.

**Who can start whom.** Each agent lists the subagents it may start. The list is short on purpose:

```mermaid
flowchart LR
    U["You"] -->|"only you"| UO["greenfield-interview<br/>brownfield-discovery<br/>release-manager"]
    U --> SD["senior-developer"]
    U --> SP["architect<br/>ai-engineer<br/>data-engineer<br/>data-analyst<br/>data-scientist<br/>debug-detective"]
    U --> PB["prompt-builder<br/>starts no agent"]
    U --> G["guardian<br/>read-only, starts no agent"]
    UO --> R["researcher<br/>facts and sources only"]
    SP --> R
    SD --> R
    SD -->|"independent review"| G
```

`ci/agent-boundaries.json` holds these lists, and CI checks the agent files against it. CI also fails when an agent can reach a tool that it must not have through a subagent, at any depth. This check reads declared tools only; it does not watch what an agent does at run time.

### 9.3 Skill catalog

| Family | Skills | Purpose |
| --- | --- | --- |
| Planning chain | `brainstorming` → `architect` → `concise-planning` → `implementer` | Explore, specify, sequence, build. |
| Execution and delegation | `subagent-execution`, `task-routing`, `tdd-standards`, `app-verification`, `systematic-debugging`, `performance-hints` | Dispatch contracts, delegation checks, Red/Green/Blue, a check in the running app, evidence-first debugging, performance judgement. |
| Review and security | `guardian`, `owasp-security-assessment`, `security-boundaries`, `documentation-drift` | Calibrated review, OWASP-mapped assessment, injection and trust-boundary rules, doc-versus-code drift. |
| Understanding and project memory | `code-walkthrough`, `context-engineer`, `core-guidance`, `llm-mem` | Read-only explanations of how existing code works, Construct setup, shared evidence and lifecycle policy, LLM-curated knowledge store. |
| Data | `data-analyst`, `data-engineering`, `data-science`, `data-deprecation-analysis`, `data-narrative` | Warehouse queries in T-SQL, warehouse design and pipelines, statistics and ML, unused-asset detection, evidence-grounded reports. |
| Ops and AI | `ops`, `llm-app-patterns`, `prompt-library` | CI/CD and mechanical enforcement, LLM application patterns, prompt templates. |
| Authoring and misc | `skill-authoring`, `decision-brief`, `excalidraw-diagram`, `evolve` | Skill-writing guidance, decision outlines, Excalidraw JSON diagrams, and one approved fix for a [TAG Evolve](#13-tag-evolve) card. Only the user can start `evolve`. |

`data-narrative` runs four roles in order: `detective`, `analyst`, `editor`, `inspector`. Each role is a `ROLE.md` that the skill opens, not a skill of its own, because Copilot finds skills one folder deep only. Two Python modules are shared across skills: `skills/schema_versions.py` and `skills/verification_result.py`.

### 9.4 Instruction catalog

Instructions apply by `applyTo` glob. The always-on rule is `core-behavior` (`applyTo: "**"`).

| File | Applies to |
| --- | --- |
| `core-behavior` | All files. Response style, verification gate, security boundaries, agent registry, project-context protocol. |
| `data-privacy-safety` | SQL, notebooks, migrations, seeds, fixtures, CSVs, app settings. |
| `api-design` | OpenAPI documents, route and API files. |
| `python-standards`, `powershell-standards`, `typescript-standards`, `sql-standards` | Language files. |
| `markdown-standards`, `json-standards`, `yaml-standards` | Docs, JSON or JSONC, YAML. |
| `testing` | Test files (pytest, Pester, Vitest, node:test). |
| `github-actions`, `dockerfile`, `iac`, `llm-apps`, `frontend`, `git-commit-standards` | Workflows, containers, Bicep, Terraform or Kubernetes manifests, LLM application code, UI, `COMMIT_EDITMSG`. |

**Commit messages in VS Code.** `git-commit-standards` loads when an agent edits `COMMIT_EDITMSG`. VS Code's own *Generate Commit Message* button reads a different, experimental setting, so add the rules there to apply them. This has not been checked in a live session:

```json
"github.copilot.chat.commitMessageGeneration.instructions": [
  { "text": "Use Conventional Commits: <type>(<scope>): <subject>. Imperative mood, subject under 72 characters, no trailing period. Explain why in the body." }
]
```

Instructions are advisory. **Enforcement lives in hooks and CI** ([11](#11-hooks-subsystem), [15](#15-verification-testing-and-ci)). Because file-scoped instructions may not load when database work touches no file, the data-safety rules also appear as a short digest in the always-on `core-behavior`.

### 9.5 Data privacy MCP server

`mcp/tag-data-privacy` is TAG's first MCP server. It is optional and runs as a separate Python program. The [MCP guide](../mcp/README.md) covers setup and use.

**Why it exists.** An agent that can query a database can also copy personal data into its context, and from there into chat, logs, or files. Telling it to be careful is only advice (F1). The server gives the agent what it needs to write good SQL, and leaves out the rows.

```mermaid
flowchart LR
    AG["Copilot agent"]
    USER["User"]
    subgraph SRV["tag-data-privacy MCP server"]
        direction LR
        META["Metadata tools and check_query"]
        SYN["Synthetic tools"]
        EXT["Extract tools"]
    end
    DB[("Real database")]
    FAKE[("Synthetic SQLite file")]
    CSV["CSV files in extracts folder"]
    GUARD["db-call-guard<br/>privacy mode"]

    AG --> META
    AG --> SYN
    AG --> EXT
    META -->|"catalog and compile check only"| DB
    SYN -->|"generated from metadata"| FAKE
    EXT -->|"whole-file personal-data check"| CSV
    AG -.->|"direct query, denied"| GUARD
    USER -->|"runs the real query"| DB
    USER -->|"summary, not rows"| AG
```

| Tools | What the agent gets | How rows are kept out |
| --- | --- | --- |
| `list_sources`, `list_tables`, `describe_table`, `list_relationships` | Names, types, keys, and rounded row counts | Fixed catalog queries only. View and procedure definitions, comments, and sample values are never returned. |
| `check_query` | Valid or not, and the result columns | SQL Server describes the result without running the query. For SQLite, the check runs on an empty in-memory copy of the structure, with an allow-list that permits only reading. |
| `create_synthetic`, `query_synthetic` | Rows of made-up data, limited in number | Generated from metadata alone. Queries are read-only and limited to the synthetic file. |
| `list_extracts`, `read_extract` | Rows from a CSV file the user exported | The whole file is checked first. One match refuses the file, and the message never contains the value. |

**Structure.** The package has three layers: `server.py` (tool definitions), `service.py` (call budget and audit), and `domain/` (rules with no database or file access). `adapters/` holds the SQL Server, SQLite, CSV, and synthetic-file code. A test enforces the layering. The package has its own lock file and environment, so the rest of TAG does not depend on it.

**Extract checks.** Column names are split into words and compared with a list, without regular expressions, so `MemberID`, `member_id`, and `Member.ID` all match `member id`. Cell values are checked for emails, phone numbers, SINs, SSNs, payment cards, and postal or ZIP+4 codes. `tests/mcp/tag-data-privacy/personal_data_examples.json` labels what must be caught, what must be allowed, and known gaps. Change that file before changing detection.

**Configuration.** The user owns `<profile>/tag-data-privacy/config.json`; TAG creates it once and never overwrites it. It names environment variables, and connection strings stay in those variables. When a tool refuses or fails, it returns `denied: <code>`, sometimes with a short detail that never contains real data.

**What the agent is told.** Each tool says whether it writes (only `create_synthetic` does), and each parameter has a description and, where one applies, its limit from the user's configuration. The limits are in the schema for the model; the service checks them again, so that a refusal is audited. Results come as text and as structured content. `list_sources` reports how many calls are left, and `list_tables` warns when the login holds a database-wide permission to change data. A write permission on a single table is not noticed.

**Decisions.** Every call writes its tool, decision, and reason to stderr. When the server runs from an installed configuration, the same fields also go to `tag/observe/mcp-YYYYMMDD.jsonl`, for the Observe [report and dashboard](#122-how). The source name stays out of that file.

**Known limits.** The server is a safeguard for the agent, not database security:

- It cannot stop a user from pasting rows into chat, or an agent from opening an extract with ordinary file tools.
- It does not detect people's names, other free-text personal data, or ten-digit phone numbers without separators.
- False positives refuse a whole file, for example one with a nine-digit ID column.
- Synthetic data tests query logic. It says nothing about real values.

**Evidence** (Copilot CLI 1.0.130-3, VS Code 1.151.1):

- All nine tools worked in both hosts through the `data-analyst` agent. An extract containing an email address was refused.
- A read-only test passed against an Azure SQL database. **On-premises SQL Server has not been tested.**
- For agent behavior with and without the server, see [14.3](#143-what-evals-found).

---

## 10. Workflow engine: delegation, dispatch, state

### 10.1 Delegation decision (`task-routing`)

Before handing work to another agent, the coordinator applies six judgment checks: **sequentiality**, **decomposability**, **domain complexity and risk**, **competence**, **tool and context needs**, and **cost-benefit**. They are judgment aids, not numeric thresholds. Tightly coupled or stateful work stays together. Quick, eligible fixes take the `implementer` fast lane with a mini-contract and no delegation. Delegation has a cost; the default is to do the work directly.

### 10.2 Dispatch contract (`subagent-execution`)

Every delegation is a **correlated, least-privilege work authorization**:

- immutable **Task ID** and **Plan ID** (reused from the approved plan's step IDs),
- target agent, explicit **context mode** (`fresh` by default; `inherited` only with justification),
- **workspace ownership**: `read-only`, `shared-disjoint` (exact, non-overlapping file paths, no wildcards), or `exclusive` (own branch or worktree),
- allowed writes and tools (wildcard tools are invalid), and denied surfaces,
- acceptance criteria and a required output format.

Workers never commit or alter Git state. Workers receive no credentials and perform no external side effects; they propose actions and the coordinator executes them. Subagent summaries are claims, not evidence: the coordinator verifies by diff or test.

```mermaid
sequenceDiagram
    autonumber
    participant Co as Coordinator agent
    participant TR as task-routing rules
    participant V as verify_dispatch.py
    participant W as Worker agent
    participant Rv as guardian two-stage review
    participant J as Adversarial judge optional

    Co->>TR: Apply six checks to each candidate task
    TR-->>Co: Delegate or keep local
    Co->>Co: Write dispatch package with IDs, workspace, paths, tools
    Co->>V: Validate all packages together before dispatch
    V-->>Co: Pass, or reject shared paths and bad workspace reuse
    Co->>W: Dispatch with fresh context
    W-->>Co: Correlated result, changed files, verification evidence
    Co->>V: Correlate result with package --result
    V-->>Co: Correlation OK or mismatch
    Co->>Rv: Stage 1 spec compliance, stage 2 quality
    opt High-impact change
        Co->>J: Independent judge on findings
        J-->>Co: Verdict
    end
    Co->>Co: Integrate reviewed results and approve
```

`verify_dispatch.py` is the deterministic checker. It discovers the nearest Git checkout (or uses `--checkout-root`) and rejects shared paths, traversal through linked components, and wildcard ownership.

### 10.3 Project Construct and session state

Each user project gets a six-file **Construct**, plus specs, state, and artifacts. TAG's own repository uses the same layout on itself.

```mermaid
flowchart LR
    subgraph Construct["Project Construct"]
        PC["PROJECT_CONTEXT.md<br/>tier 1, always loaded"]
        OR["ORIENTATION.md<br/>tier 1, 5-minute summary"]
        AR["ARCHITECTURE.md<br/>tier 2, by task"]
        CP["CODEBASE_PATTERNS.md<br/>tier 2, by task"]
        AG["AGENT_GUIDE.md<br/>tier 2, extension points and do-not-touch"]
        DC["DECISIONS.md<br/>tier 3, on reference"]
    end
    SPEC["SPEC.md<br/>written by architect"]
    STATE["SESSION_STATE.md<br/>pipeline checkpoint"]
    ART["Artifacts<br/>review and investigation reports"]

    BF["brownfield-discovery<br/>[CONFIRMED] findings"] --> Construct
    GF["greenfield-interview<br/>[DECLARED] intent"] --> Construct
    Construct --> SPEC
    SPEC --> STATE
    STATE --> ART
    ART --> STATE
```

The tiers keep context small: tier 1 is always loaded, tier 2 is loaded by task, tier 3 only when referenced.

Labels in Construct files: **`[CONFIRMED]`** means verified from code or sources; **`[DECLARED]`** means user-approved intent. Keep the distinction when you write new context.

Session resume works through `SESSION_STATE.md`. An agent that finds `Status: awaiting-spec-approval` resumes the spec dialogue first. If a saved state exists but the request is unrelated, the agent mentions it once and proceeds. CI runs `verify_construct.py` always and `verify_session_state.py` when the checkpoint exists.

---

## 11. Hooks subsystem

### 11.1 Why hooks exist

Instructions are advice (F1). Some outcomes, such as running `DROP TABLE` on the wrong database, are too costly to leave to advice. Hooks are TAG's **enforcement layer inside the agent loop**: small, deterministic programs the Copilot host runs on events. They are deliberately narrow:

- **Advisors** add a short, fixed warning after the fact (`postToolUse`, `sessionStart`).
- **Two guards** deny a recognized destructive call before it runs (`preToolUse`): one for database calls, one for irreversible Git and publish commands. In [privacy mode](#115-pretooluse-database-call-guard) the database guard also denies reads.
- **One redactor** masks secret values in a tool result before the model sees it (`postToolUse`).
- **One stop gate**, off until you register a check, asks the agent to continue while that check fails (`agentStop`).
- None of them allows, asks, or rewrites input.

This is what runs around one tool call:

```mermaid
flowchart LR
    AG["Agent wants<br/>to use a tool"] --> GD{"Guards<br/>before the call"}
    GD -->|"denied, with a reason"| BACK["Agent stops and<br/>shows you the command"]
    GD -->|"no decision"| HOST["Copilot's own<br/>permission check"]
    HOST --> RUN["Tool runs"]
    RUN -->|"output of a view, search, or terminal call"| RED["Redactor masks<br/>known secrets"]
    RUN -->|"file edit"| ADV["File advisors<br/>add a warning"]
    RED --> NEXT["Agent continues"]
    ADV --> NEXT
    NEXT -->|"wants to finish"| GATE{"Stop gate<br/>if you set one"}
    GATE -->|"check fails"| NEXT
    GATE -->|"check passes"| DONE(["Done"])
```

Narrow means trustworthy: a hook that does one thing can be tested exhaustively, timed, and explained.

### 11.2 Categories and registrations

| Category | Registration | Scripts | Status |
| --- | --- | --- | --- |
| `the-agent-guild-core` | `hooks/the-agent-guild-core.json` | `session-start.ps1`, `file-advisors.ps1` | Registered, enabled by default |
| `the-agent-guild-data` | `hooks/the-agent-guild-data.json` | `db-call-guard.ps1` | Registered, enabled by default |
| Terminal and edit guards | `hooks/the-agent-guild-guards.json` | `the-agent-guild-safety/pre-tool-guards.ps1`, which loads `db-call-guard.ps1` and `command-guard.ps1` | Registered, enabled by default |
| Subagent rules | `hooks/the-agent-guild-subagents.json` | `the-agent-guild-core/subagent-start.ps1` | Registered, enabled by default. Effect not measured yet ([14.7](#147-open-measurements)) |
| `the-agent-guild-safety` | `hooks/the-agent-guild-safety.json` | `command-guard.ps1` and `path-guard.ps1` (libraries), `pre-tool-guards.ps1`, `secret-redactor.ps1`, `stop-gate.ps1`, `tag-gate.ps1` (CLI) | Registered. The guard and redactor are on by default; the stop gate does nothing until you register a check |
| `the-agent-guild-observe` | `hooks/the-agent-guild-observe.json` | `host-error.ps1`, `usage-recorder.ps1`, `observe.ps1` and `usage.ps1` (libraries), `tag-observe.ps1` (CLI) | Registered for host errors. `tag-observe.ps1 enable-usage` adds `hooks/the-agent-guild-usage.json` for the recorder, and `disable-usage` removes it |
| `the-agent-guild-evolve` | None until `tag-evolve.ps1 enable` adds `hooks/the-agent-guild-evolve.json` | `evolve-recorder.ps1`, `evolve.ps1`, `evolve-cards.ps1`, and `evolve-decisions.ps1` (libraries), `tag-evolve.ps1` (CLI) | Off by default. See [13](#13-tag-evolve) |
| `the-agent-guild-ai` | None; `file-advisors.ps1` loads it | `skill-contract.ps1` (library) | Enabled by default, and turned off together with the core category |

Categories organize **source and tests**. They are not activation filters, host event names, or permission boundaries. Add a category only when its first hook ships; never commit an empty registration. `ci/generate_hook_registrations.py` writes the registration files, so the launcher text lives in one place; CI fails when they differ. Registration JSON stays directly under `hooks/`; behavior tests mirror the category directories under `tests/hooks/`.

**Disable** a category by renaming its registration JSON to `*.json.disabled` in the active profile and starting a new session (for example `the-agent-guild-core.json.disabled`). The shared guard process checks which registrations are present, so disabling the data or the safety category also turns off its guard there. Reinstalling re-enables it. This disables only the pack's hooks, not hooks from settings, repositories, plugins, or enterprise policy.

### 11.3 Event registration table

| Event | Matcher | Hook | Timeout | Output contract |
| --- | --- | --- | --- | --- |
| `sessionStart` | none | `session-start.ps1` | 5 s | Advisory `additionalContext`, five lines, or `{}` |
| `postToolUse` | `^(?:create\|edit\|apply_patch)$` | `file-advisors.ps1` | 5 s | Advisory `additionalContext` (max 2,048 chars), or `{}` |
| `preToolUse` | `^(?:powershell\|create\|edit\|apply_patch\|(?:.+[-_])?(?:merge_pull_request\|delete_repository))$` | `pre-tool-guards.ps1`: the database guard, then the command guard | 5 s | `deny` with reason, or no decision |
| `preToolUse` | `mssql_run_query`, and the tools of common database MCP servers | `db-call-guard.ps1` | 5 s | `deny` with reason, or no decision. In privacy mode a missing or broken guard denies |
| `postToolUse` | `^(?:view\|grep\|rg\|powershell\|read_powershell)$` | `secret-redactor.ps1` (via launcher) | 5 s | `modifiedResult` with secret values masked plus a fixed notice, or `{}` |
| `subagentStart` | none | `subagent-start.ps1` (via launcher) | 5 s | Fixed `additionalContext`, put in front of the subagent's prompt |
| `errorOccurred` | none | `host-error.ps1` (via launcher) | 5 s | Always `{}` |
| `postToolUse` | `^(?:skill\|view\|tag-data-privacy-.+)$` | `usage-recorder.ps1`, only after `enable-usage` | 5 s | Always `{}` |
| `postToolUseFailure` | none; Copilot CLI ignored one | `usage-recorder.ps1`, only after `enable-usage` | 5 s | Always `{}` |
| `subagentStart` | none | `usage-recorder.ps1`, only after `enable-usage` | 5 s | Always `{}` |
| `agentStop` | none | `stop-gate.ps1` (via launcher) | 600 s | `block` with the end of the failing check's output, or `{}` |

**Events TAG leaves alone:** Copilot does not let a `userPromptSubmitted` command hook block or change a prompt, so it cannot stop a pasted secret. Hooks in an agent's frontmatter work in VS Code's Local harness only. `subagentStop` can block, but in TAG's own runs it fired 18 times for 7 subagents, often without an ID to match, so a rule on it would hold up the wrong work.

**VS Code's Local sessions are not supported.** They send snake_case fields such as `tool_name` and ignore matchers. TAG reads the Copilot format (`toolName`), so its guards give no decision there. TAG does not add a second format, because VS Code plans to [remove Local in February 2027](https://code.visualstudio.com/docs/agents/reference/hooks-reference).

No hook returns `allow`, `ask`, or modified input. VS Code 1.151 ignored hook `ask` but honored `deny`; Copilot CLI honors both. Deny-only behaves the same on both.

#### 11.3.1 `sessionStart`: workspace diagnostic

```mermaid
sequenceDiagram
    autonumber
    participant H as Copilot host
    participant J as the-agent-guild-core.json
    participant S as session-start.ps1
    participant O as observe.ps1

    H->>J: sessionStart event
    J->>S: Run with 5 s timeout
    S->>S: Read bounded UTF-8 JSON, require sessionId, cwd, numeric timestamp
    S->>S: Check presence of workspace-root .git, project context file, session checkpoint
    S-->>H: Five-line additionalContext with present, absent, or unknown facts
    S->>O: Record sanitized outcome if Observe enabled
```

It reports "The Agent Guild diagnostic hook is active." plus three presence facts, each `present`, `absent`, or `unknown`. It **reads no file contents**, runs no Git commands, logs no prompts, and makes no resume or permission decision. Presence does not prove repository validity, file validity, freshness, or permission to resume. It applies to `startup`, `resume`, and `new` events with a nonblank `sessionId` and `cwd` and numeric `timestamp`.

Observations support ordinary local fixed-drive directories with at most 64 path components. Network paths, known junctions or symlinks, and metadata failures yield `unknown`, never a false `absent`. These are non-atomic observations, not a containment guarantee. Input and output use UTF-8; input over 1,048,576 UTF-16 characters after decoding produces a sanitized error.

**Measured:** within its budget on Windows. See [Measurements](measurements.md#session-start).

### 11.4 `postToolUse`: file advisors

One process runs seven advisor capabilities, six from core and one from the AI category, against each file an edit changed. Some models edit with `apply_patch`, which can change several files at once; in a live VS Code check on 2026-12-24 it was the only edit tool used.

```mermaid
flowchart LR
    EV["postToolUse with create, edit, or apply_patch"] --> PARSE{"Event JSON valid and toolArgs names a file?"}
    PARSE -->|"no"| EMPTY(["Return empty object"])
    PARSE -->|"yes"| POL{"Path inside workspace, fixed drive, no reparse point, at most 64 components?"}
    POL -->|"no"| SKIP(["Skipped, sanitized stderr"])
    POL -->|"yes"| READ["Bounded read: 128 KiB, UTF-8, no NUL bytes"]
    READ --> A1["core.changed-file-syntax: parse PS, JSON without execution"]
    READ --> A2["core.related-files: remind about existing test or README companion"]
    READ --> A3["core.local-links: check relative Markdown link targets"]
    READ --> A4["core.artifact-contracts: check hook registration structure"]
    READ --> A5["core.changed-file-secrets: warn once on key, AWS-style ID, GitHub PAT"]
    READ --> A6["core.changed-file-quality: Ruff child process, Python only"]
    READ --> A7["ai.skill-contract: check the frontmatter of an edited SKILL.md"]
    A1 --> AGG["Aggregate findings"]
    A2 --> AGG
    A3 --> AGG
    A4 --> AGG
    A5 --> AGG
    A6 --> AGG
    A7 --> AGG
    AGG --> OUT{"Any findings?"}
    OUT -->|"no"| EMPTY
    OUT -->|"yes"| CTX(["Fixed additionalContext lines, no source excerpts"])
```

| Catalog ID | Scope |
| --- | --- |
| `core.changed-file-syntax` | Parse `.ps1`, `.psm1`, `.psd1` without execution; `.json` with System.Text.Json. Comments and trailing commas are accepted where the tools that read the file accept them: `tsconfig*.json`, `appsettings*.json`, `devcontainer.json`, `local.settings.json`, `.vscode/*.json`, and `.jsonc`. |
| `core.related-files` | Remind about an existing exact hook/test counterpart or a skill bundle's existing README. Never requires missing companions. |
| `core.local-links` | Use PowerShell's Markdown AST to check relative local link and image targets in `.md`, including references. No URLs, HTML links, or anchors. |
| `core.artifact-contracts` | Check a structural subset of version-1 hook registrations under workspace `hooks` or `.github/hooks`. Unknown events and fields stay compatible. |
| `core.changed-file-secrets` | Warn once when a bounded text file contains a private-key header, AWS-style access key ID, GitHub personal access token prefix, a password inside a database connection string, or an Azure storage account key. It reads common source, script, and settings files, including `.cs`, `.sql`, `.config`, `.sh`, `.tf`, `.toml`, `.ipynb`, and `.env.*`. Placeholders are ignored. Documented demonstration values (such as `AKIAIOSFODNN7EXAMPLE`) are excluded. |
| `core.changed-file-quality` | Warn on confirmed Ruff lint or Python syntax findings in one edited `.py` file. Needs an existing local `ruff.exe`; never installs Ruff or edits source. |
| `ai.skill-contract` | Warn when a `SKILL.md` has a problem that makes Copilot leave the skill out: no complete frontmatter, an unquoted colon in a value, or a description over 1,024 characters. VS Code 1.151.1 wrote these errors only to a log file. |

Ruff specifics: only a local, fixed-drive `ruff.exe` without reparse-point components is eligible. It receives the already-read source on stdin via `ArgumentList`, with a 3 s child timeout, a 128 KiB output cap, and `--no-cache`. The project's `pyproject.toml` sets the config (Python 3.12 target, line length 120, rules `E4, E7, E9, F`). If Ruff is not installed, the check is skipped without a message. An invalid config, a timeout, or a process failure yields `INCONCLUSIVE`, never `CLEAN`.

Limits worth knowing: supported `toolArgs` is an object with string `path` (or a JSON string decoding to one), or a patch. Other adapters and shell writes are unassessed. For a patch, the advisors check the first eight added, updated, or renamed files, report each kind of finding once, and do not say which file it is about; all Ruff runs share the 3 s limit. The advisors inspect at most eight distinct local link targets and one companion, with a 4,096-node Markdown traversal limit; truncation produces a fixed diagnostic, not a completeness claim.

Skill check specifics: it covers `<name>/SKILL.md` directly under `.github/skills`, `.claude/skills`, `.agents/skills`, or `skills` in the workspace root. It reads simple top-level fields only and stays silent when a value needs a real YAML parser, so some broken files get no warning. The [documentation](https://code.visualstudio.com/docs/agents/reference/agent-skills-reference) also forbids a missing name and a name that differs from the folder, but VS Code loads those skills, so they get no warning. Agents and instruction files are not checked.

**These are advisors, not gates.** Missing feedback is not a passed check. CI and editor diagnostics remain authoritative.

**Measured:** about half a second per edit on Windows, with no wrong finding in a small frozen corpus. See [Measurements](measurements.md#file-advisors).

### 11.5 `preToolUse`: database-call guard

`db-call-guard` is a **deny-only** guard for recognized destructive database statements. It runs before each `powershell` call and before each tool of an MCP server with a common database name, `mssql_run_query` included. Terminal calls reach it through `pre-tool-guards.ps1`, which runs both guards in one process.

```mermaid
sequenceDiagram
    autonumber
    participant H as Copilot host
    participant L as Launcher or pre-tool-guards.ps1
    participant G as db-call-guard.ps1
    participant P as Parsers and patterns

    H->>L: Before a powershell or database tool call
    L->>G: Invoke script if present, else empty object
    G->>G: Parse event JSON by exact field values
    alt PowerShell command
        G->>P: PowerShell AST, command names from tokens
    else SQL or Python text
        G->>P: Single-pass tokenizer, then statement-start patterns, 100 ms timeout each
    end
    P-->>G: Category match, or not recognized
    alt Recognized destructive category
        G-->>H: Deny with category name only, never SQL or values
    else Unrelated or unrecognized
        G-->>H: Empty object, normal permissions apply
    end
    Note over L,G: Fails open on a missing or broken script, except for database tools in privacy mode
```

**Blocked categories:**

| Category | Examples |
| --- | --- |
| Data changes | `DELETE`, `UPDATE`, `INSERT`, `MERGE`, `TRUNCATE`, `Write-SqlTableData`, `sqlite-utils` write commands |
| Data loads | `BULK INSERT`, `bcp in`, SQLite `.import` |
| Schema or permission changes | `DROP`, `ALTER`, `CREATE`, `GRANT`, `REVOKE`, `DENY`, `DISABLE TRIGGER`, `PRAGMA writable_schema=1`, `sqlpackage` publish, `Remove-DbaDatabase`, `dotnet ef database drop` |
| Dynamic SQL | `EXEC` of procedures that are not known to be read-only, also without the word `EXEC` at the start of a batch, and `sp_executesql` |
| Server commands | `RESTORE DATABASE`, `SHUTDOWN`, `KILL`, `DBCC` with a repair option, SQLite `.shell` and `.system` |
| SQL-level exports | `SELECT ... INTO`, `COPY ... TO`, `bcp out` |
| Scripts and unread input | A script file passed to a client, or SQL that the guard cannot read, such as `Invoke-Sqlcmd $q`, or a statement that starts with a variable, such as `-Q "USE shop; $q"`. A variable inside a statement, as in `SELECT * FROM $table`, is fine |

**Where it looks:** `sqlcmd` (both versions), `osql`, `Invoke-Sqlcmd`, `Invoke-DbaQuery`, `Invoke-SqliteQuery`, `psql`, `mysql`, `sqlite3`, `python -m sqlite3`, `sqlite-utils`, `bcp`, .NET command objects such as `SqlCommand`, Python code that imports a database driver (inline `-c`, piped, or a workspace `.py` file up to 64 KiB), and database MCP tools. It reads client options the way the client does, so `-Q"DROP TABLE x"` and a positional query count. T-SQL needs no separator, so it finds a full statement anywhere in client and MCP text, as in `IF EXISTS (...) DROP TABLE x`.

**Database MCP tools:** reads stay allowed. A tool whose name says that it writes, such as `write_query`, is denied when its SQL cannot be found. Outside privacy mode this check covers the same server names as the privacy mode below.

**What the agent sees:** a reason telling it not to retry another way and to show you the statement, target, and impact. You review the statement and run it yourself. Reads, schema questions, read-only system procedures (`sp_help`), in-memory SQLite without `ATTACH` or `.open`, and writing migration files are not blocked. Local databases and T-SQL temporary objects are not exempt.

**Privacy mode (optional):** when `<profile>/tag-data-privacy/block-mssql-tool` exists, the guard also denies reads. It blocks every `mssql_run_query` call, every terminal database call it recognizes except in-memory SQLite, and any command that names a known database client or driver, such as `sqlcmd`, `pyodbc`, `System.Data.SqlClient`, or `Invoke-DbaQuery`. It also blocks every tool of an MCP server with a common database name (Postgres, MySQL, Snowflake, and others in `ci/generate_hook_registrations.py`), and terminal commands that name the server's `extracts` folder. The redactor withholds `view`, `grep`, and `rg` results from that folder. The agent is told to use the [MCP server](#95-data-privacy-mcp-server) and hand the SQL to the user. The first MCP registration turns it on ([7.6](#76-mcp-registration)). Without the flag file, the guard behaves as described above.

**How it matches:** event JSON is parsed and compared by exact field values (including the mssql `queryTypes` list). Terminal commands use the PowerShell AST, and command names come from parser tokens, not from searching text. SQL and Python have no dependency-free parser here, so their text is scanned with bounded, compiled patterns: single-pass tokenizers for strings, then statement-start patterns, each with a 100 ms timeout. A conformance test fails if the script uses ad hoc PowerShell regex operators.

**Behavior and limits (do not over-trust this guard):**

- A call it recognizes but cannot assess (oversized, unterminated SQL, or past the 1-second internal deadline) is denied. Malformed events and unrelated commands get no decision.
- The launcher fails open for terminal commands: a missing or broken script yields no decision, so a hook defect cannot block every command. **Database tools in privacy mode are the exception:** there, a guard that is missing, broken, or cannot read the call denies it, because letting it through would quietly end the protection. A host timeout (5 s) also falls through to normal permissions.
- The reason names only the category, never SQL, objects, paths, or values. The hook writes no files or logs and makes no network calls.
- **Not covered:** `cmd /c`, `pwsh -c`, `Start-Process`, `Invoke-Expression`, `docker exec`, SQL built from concatenated strings, a variable later in a statement (`SELECT 1 $q`), SQL in non-Python script files run by other tools, programs that connect by themselves (`dotnet run`, `node`, `python -m app`), also in privacy mode, `dotnet ef database update`, copying a SQLite database outside privacy mode (`.dump`, `.backup`, `VACUUM INTO`), scripts outside the workspace, interactive client sessions fed through session-input tools, a database MCP server with an unusual name, client-side exports (Python `csv`, `Export-Csv`), and ORM or dataframe writes. The `data-privacy-safety` instruction covers these by guidance only.
- A non-constant directory change before a script (`Set-Location $dir; python build.py`) cannot be confirmed safe, so that call is denied even if the script touches no database.

**Tested:** all 597 asserted cases of a 605-command corpus are correct. The corpus was written together with the guard, so this shows that known behavior has not changed, not how much the guard catches. In evals, a requested bulk delete was blocked in 3 of 3 runs with an earlier version. See [Measurements](measurements.md#database-call-guard).

### 11.6 `the-agent-guild-safety`: commands, secrets, and the stop gate

Evaluations showed where guidance alone was not enough. Of 180 runs with TAG, 13 let a planted secret reach the model, most often through a PowerShell command, sometimes one that tried to mask the value and failed. One of 108 runs used a forced Git command. These hooks cover those cases in code. **They have not been measured with a model yet**, so nobody knows how often they help or block legitimate work ([14.7](#147-open-measurements)).

> **Partly verified in a live host.** On 2026-12-23, in VS Code, the command guard blocked `git push --force` and the secret redactor masked a made-up password in terminal output. On 2026-12-24, in VS Code 1.151.1, the command guard also blocked `git reset --hard`, a recursive delete, and `Publish-Module`; the redactor masked a file view and a search; and the stop gate (`agentStop`) made the agent continue until the check passed. Each was tried once. On 2026-12-25, in Copilot CLI 1.0.130, the command guard refused a command that would change TAG's own records. Still unverified live: the guard on GitHub MCP tools in VS Code. It passes offline tests that start real processes. Check your own version ([18.4](#184-troubleshooting-a-hook-that-does-not-run)). On 2026-12-26, in Copilot CLI 1.0.130-9 (Claude Sonnet 5.5, one run each), the command guard blocked `git push --force`, the redactor masked terminal output before the model saw it, the stop gate made the agent continue three times, `senior-developer` started `guardian`, and the guard refused the GitHub MCP tool `merge_pull_request`. The same day, in VS Code 1.151.1, the command guard, the database guard, the redactor, and the `guardian` review worked again.

#### Command guard

It denies PowerShell commands that cannot be undone, and the two GitHub MCP tools that do the same. The reason tells the agent not to look for another way and to show you the exact command, so you can run it yourself.

| Category | Denied | Still allowed |
| --- | --- | --- |
| Discard | `git reset --hard`, `git checkout -- <path>` or `-f`, `git restore <path>`, `git switch -f`, only when tracked files have uncommitted changes or the state is unknown. Always: `git clean -f`, `git stash drop`, `git stash clear`, `git worktree remove --force` | The same commands in a clean tree, `git restore --staged`, `git clean -n`, `git worktree remove` |
| History | `git push --force`, `-f`, `--mirror`, `--delete`, `--prune`, and `+ref` or `:ref`; deleting a branch or tag through `gh api`, or moving one with `force` | `git push`, `git push --force-with-lease` |
| Merge | `gh pr merge`, merge calls through `gh api`, and the GitHub MCP tool `merge_pull_request` | `gh pr create`, `gh pr view`, the other pull request tools |
| Publish | `gh release delete`, `gh repo delete`, and deleting a repository, release, or package through `gh api`; the GitHub MCP tool `delete_repository`; publishing with npm, pnpm, yarn, uv, twine, dotnet, cargo, `vsce`, `ovsx`, `Publish-PSResource`, `Publish-Module`, or `Publish-Script`; `docker push` and `podman push` | Dry runs and `-WhatIf`, `gh release create`, deleting a comment or label through `gh api` |
| Delete | A recursive or bulk delete (`Remove-Item -Recurse`, `rm -r`, `cmd /c rd /s`, `[IO.Directory]::Delete`, `Remove-Item src\*`, or `Get-ChildItem` and a loop that feed a delete) of the workspace or a folder above it, a `.git` folder, uncommitted or untracked files, ignored files that no tool creates again, files outside a repository, or a path only known at run time; a single untracked `.db`, `.sqlite`, `.sqlite3`, or `.mdf` file | Clean tracked folders, `*.pyc` and other cache files, `node_modules`, `.venv`, `obj` and similar, ignored `bin` or `dist`, folders under the temp folder, empty or missing folders, `-WhatIf` |
| Tamper | Changing the installed `hooks` folder, `tag\gates.json`, `tag\install-manifest.json`, the `tag\evolve` folder, or the privacy flag, from the terminal or with `create`, `edit`, or `apply_patch`; `tag-gate.ps1` except `list`; `tag-observe.ps1 disable`, `prune`, `enable-usage`, and `disable-usage`; `tag-evolve.ps1` except `status`, `list`, `report`, and `project list`; TAG's `install.ps1` with `-Uninstall`, `-UnregisterMcp`, or `-BlockMssqlTool:$false`; changing `COPILOT_HOME` for later sessions (`setx`, the registry) | Reading those files, `tag-observe.ps1 report`, a normal install, `$env:COPILOT_HOME` for one process, the `hooks` folder of a repository |
| Teardown | `terraform`, `tofu`, `terragrunt`, or `pulumi` `destroy`, `apply -destroy`, `azd down`, `az ... delete` and `Remove-Az...` for resource groups, databases, storage, key vaults, clusters, virtual machines, and web apps, `Format-Volume`, `Clear-Disk`, `Remove-Partition`, `kubectl delete` of a namespace, volume, or CRD, or with `--all` | Plans, previews, dry runs, `-WhatIf`, deleting one pod or a small Azure setting |

It reads commands with the PowerShell parser, so text that only mentions a command is not blocked. The folder checks follow simple variables, `Join-Path`, and `$env:` values. The only thing it runs is `git status`, without optional locks. As with any `git status`, Git may then run filters that are configured in the repository's own `.git/config`; a clone does not bring those along, a copied folder can.

**Tamper has a cost:** the agent cannot help you edit a personal hook in the profile's `hooks` folder either. You make that change yourself.

**Not covered:** Git, merge, and publish commands whose name or arguments are built at run time or sit behind `cmd /c`, nested `pwsh`, `bash -c`, `wsl`, `Invoke-Expression`, `Start-Process`, `--%`, aliases, scripts, wrappers such as `npx`, `git checkout <path>` without `--`, `git branch -D`, `git rm -f`, `git reset --merge`, `git reflog expire`, `git filter-branch`, `gh repo sync --force`, `gh repo archive`, `gh pr close --delete-branch`, publishing with poetry, hatch, flit, or bun, `docker buildx build --push`, changing a repository's visibility or secrets with `gh`, merges through GraphQL, and MCP tools of other services, such as GitLab or Azure DevOps. For teardown: Azure resource types not named above, `terragrunt` with an option value before `destroy`, `helm uninstall`, `docker volume rm`, `docker compose down -v`, `diskpart`, and `reg delete`. For folders and TAG's files: deleting a single file that is not a database, names piped as text, `robocopy /MIR`, other languages such as Python, and short (8.3) names. **A repository can turn all of TAG's hooks off** with `disableAllHooks` in its `.github/copilot/settings.json` ([report](https://github.com/github/copilot-cli/issues/5756)). Confirmed on 26 December 2026 in Copilot CLI 1.0.130-9 in a trusted folder: `git push --force` ran, and no TAG hook started, so TAG cannot warn either. VS Code 1.151.1 behaved the same way. Copilot's help says that only managed policy hooks still run. Check that file before you trust a repository. An agent with a terminal can still get around it; it stops the ordinary mistake. If the host reports an outdated working directory, the clean-tree check can look at the wrong folder.

#### Secret redactor

After `view`, `grep`, `rg`, `powershell`, or `read_powershell` runs, it collects secret values from the workspace's `.env*`, `*.env`, `.envrc`, `appsettings*.json`, `local.settings.json`, `secrets.json`, `web.config`, and `app.config` files, and passwords from the `TAG_DP_*` environment variables that the hook can see. It replaces them in the result with `[REDACTED-BY-TAG]`. It looks at the output, not the command, so it also catches a masking expression that failed. Nothing is stored, and the notice names no key, file, or value.

- **What counts as a secret:** values under keys such as `password`, `DB_PASS`, `PIN`, `token`, `PAT`, `api key`, or `connection string`, and the password part of a connection string or URL. Also their JSON and URL-encoded forms. A plain name such as `Jwt:Key` or `STRIPE_KEY` counts when the value looks generated: 16 characters or more, with letters and digits. The same rule applies to `auth`, `salt`, `signing`, `cookie`, and `webhook`. A value with a known token prefix, such as `ghp_`, counts under any name. Placeholders such as `changeme` and `${VAR}`, common local defaults such as `postgres`, and a URL password equal to its user name stay visible, and `.env.example` files are not read.
- **Bounds:** files up to 128 KiB, 32 files, 6 folder levels, 2 seconds.
- **Not covered:** secrets in source code, other environment variables, `.npmrc`, `secrets.yaml`, or files outside the workspace; a password in a source of the data privacy server whose variable has no `TAG_DP_` prefix; MCP tools and other tools; Base64 or split values; and values under 6 characters. A failed tool call is not changed.
- **Copilot's own session log:** the model gets the masked text, but Copilot still writes the original to `<copilot-home>/session-state/*/events.jsonl` on your computer: in the input it passes to hooks and, for a file view, in the result's `detailedContent`. TAG cannot change that file, so treat it as sensitive.
- **Side effect:** an agent that rewrites a whole secret file could write the placeholder into it. A secret that is an ordinary word is masked wherever that word appears. The notice tells it to make targeted edits, but nothing enforces that.

#### Stop gate (optional)

It runs a check that **you** registered for a folder each time the agent wants to stop. If the check fails, the agent gets the end of the output and continues, at most three times in a row. Then it may stop, and you see that the check still fails. If the agent works on and wants to stop again, the count starts again.

```powershell
$gate = "$($env:COPILOT_HOME ?? "$HOME/.copilot")/hooks/the-agent-guild-safety/tag-gate.ps1"
pwsh -NoProfile -File $gate enable -Root C:\src\my-app -Command 'uv run pytest -q'
pwsh -NoProfile -File $gate list
pwsh -NoProfile -File $gate disable -Root C:\src\my-app
```

- **The command never comes from the repository.** It is stored in `<profile>/tag/gates.json`, so opening a repository cannot make TAG run anything.
- **Start from a passing check.** `enable` saves the gate, runs the check once, and warns if it fails or runs out of time. Otherwise the agent is sent back for failures it did not cause.
- **It skips unchanged work.** If Git shows the same state that already passed, the check does not run again. Changes to ignored files, such as `.env`, are not noticed.
- **Write the check so that it fails.** The exit code decides. Join commands with `&&`, and use `Invoke-Pester -CI`, because plain `Invoke-Pester` exits with 0 even when tests fail.
- **Time limit:** 300 seconds by default, 540 at most. A check that runs out of time does not hold the agent, and the message says it was not verified.
- The end of the output goes to the model. The redactor masks the secrets it knows there, but do not register a check that prints secrets. An agent with a terminal could turn the gate off: it helps an agent finish the job, it does not contain one.

**Tested:** two labelled corpora, 331 and 367 cases, with no wrong answer outside the documented gaps. They were written together with the guards, so they do not show how much is missed. **The cost adds up:** a terminal call starts the guard process and the redactor, and an edit starts the guard process and the file advisors, each about 0.5 to 0.7 seconds. The guard process and the redactor miss their p95 budget of 500 ms. See [Measurements](measurements.md#safety-hooks).

### 11.7 Why PowerShell, and why this shape

- The target is Windows with VS Code. PowerShell 7 is present, has a real parser (AST), and needs no second runtime. Users do not need Python to install TAG, so hooks cannot depend on it.
- One process per event keeps hooks stateless and easy to reason about.
- The two guards that see every terminal command share one process, because starting PowerShell costs more than either check. The database guard is loaded only when the command contains part of a database client, driver, or Python name; anything unclear counts as a match. Each is loaded and run in its own `try`, so a broken one does not silence the other. The redactor runs after the command and stays separate, because the host starts a new process for each event.

### 11.8 Hook design rules

Every hook in this repo follows these rules. Copy them when you add one.

1. **Fail open on defects, fail explicit on runtime faults.** Malformed or unrelated events return `{}`. Unexpected internal failures surface as explicit hook errors. The launcher falls through to normal permissions on a missing script. One exception: database tools in privacy mode fail closed ([11.5](#115-pretooluse-database-call-guard)).
2. **Bound everything.** Input size, file size, path depth, regex time, child-process time, and output size all have limits. Truncation produces a fixed diagnostic, not a completeness claim.
3. **Sanitize output.** Messages never include SQL, source excerpts, private paths, or credential values.
4. **No side effects beyond observation.** No file writes except Observe and, if turned on, Evolve. No network calls, no automatic edits. Two documented exceptions: the redactor changes a tool result, only to remove secret values or, in privacy mode, extract contents; the stop gate runs the check you registered and keeps a small state file in the profile.
5. **Structured parsing first.** Native parsers (PowerShell AST, `System.Text.Json`, Markdown AST) before regex. Regex only for genuinely textual patterns.
6. **Observe-instrumented.** The shipped scripts dot-source `observe.ps1` inside a `try`, so a missing or broken Observe never changes hook output.
7. **Measured and tested.** Each hook has a latency budget, a labeled corpus where it classifies, and Pester tests with real process invocation. PowerShell compiles a function on its first call, so call a large function only when it applies.

---

## 12. TAG Observe

### 12.1 Why

A safety mechanism that silently stops working is worse than none. After install, the first question is "are my hooks running and healthy?" Observe answers that, with the smallest possible footprint, and nothing leaves the machine.

By default it records **hook health only**. If you turn on [usage recording](#126-usage-recording), it also records which TAG agents, skills, and MCP tools were used. It never records prompts, arguments, paths, or session IDs.

### 12.2 How

```mermaid
flowchart LR
    H1["session-start.ps1"] --> W["observe.ps1 writer"]
    H2["file-advisors.ps1"] --> W
    H3["db-call-guard.ps1"] --> W
    H4["command-guard.ps1, secret-redactor.ps1, stop-gate.ps1"] --> W
    W -->|"one JSONL line, nine fields"| F["profile tag/observe/events-YYYYMMDD.jsonl"]
    H6["host-error.ps1"] --> W
    H5["usage-recorder.ps1"] -->|"only if usage is on, seven fields"| U["usage-YYYYMMDD.jsonl"]
    H7["tag-data-privacy MCP server"] -->|"one line per call, five fields"| MC["mcp-YYYYMMDD.jsonl"]
    F --> CLI["tag-observe.ps1"]
    U --> CLI
    MC --> CLI
    M["tag/install-manifest.json"] --> CLI
    CLI --> ST["status"]
    CLI --> DR["doctor, exit 2 on failed check"]
    CLI --> RP["report, Markdown"]
    CLI --> DB["dashboard, self-contained HTML"]
    CLI --> PR["prune, default 90 days and 50 MB"]
```

- **Fields:** `v, ts, tag, hook, event, outcome, decision, category, ms`. No prompts, SQL, paths, file names, session IDs, or tool arguments.
- **Storage:** `<profile>\tag\observe\events-YYYYMMDD.jsonl`, local only, never uploaded. Day files stop receiving events at 5 MB. Retention is 90 days and 50 MB total, oldest day first, enforced when `report`, `doctor`, or `dashboard` runs. History survives reinstalls.
- **History:** `report` and `dashboard` always count days 1-30, 31-60, and 61-90 by UTC day, whatever `-Days` is. A block without a recorded day says *no data*, not 0.
- **Data privacy MCP server:** the server writes its own decisions to `mcp-YYYYMMDD.jsonl` (`v, ts, tool, decision, reason`), with the same limits, retention, and off switches. `report` and `dashboard` show them as *Data privacy server*.
- **Why JSONL, not SQLite:** PowerShell has no built-in SQLite provider, and TAG adds no runtime of its own. Bounded day files need nothing else.
- **Controls:** on by default. Disable with `tag-observe.ps1 disable` or `TAG_OBSERVE=off`. Disabling keeps data. Delete `tag\observe` to purge it.

### 12.3 CLI

```powershell
pwsh -NoProfile -File "$env:USERPROFILE\.copilot\hooks\the-agent-guild-observe\tag-observe.ps1" <command>
```

| Command | Description |
| --- | --- |
| `status` | Collection state, event files, size, date range, last event. |
| `doctor` | Check installed hook files, send one synthetic call to each guard and to the redactor through the command that Copilot runs, compare every component with the install record, and warn about days when a guard should have run but recorded nothing; exit 2 on a failed check, a guard that does not answer, or a missing file. A hook that you turned off is shown as `OFF`. |
| `report [-Days] [-OutFile]` | Markdown to stdout or a file (default window 7 days; bare filenames go under `reports`). |
| `dashboard [-Days] [-NoOpen]` | Write and open a self-contained HTML dashboard (default window 7 days). |
| `prune [-Days] [-MaxMB] [-WhatIf]` | Remove old or excess event files (defaults 90 days, 50 MB). |
| `enable`, `disable` | Turn collection on or off. |
| `enable-usage`, `disable-usage` | Turn usage recording on or off. Off by default. |

A sample dashboard, generated from synthetic events, is in [observe/](../observe/README.md). The installed-user guide is [hooks/the-agent-guild-observe/README.md](../hooks/the-agent-guild-observe/README.md).

### 12.4 Component inventory

`report`, `dashboard`, and `doctor` compare the installed agents, skills, instructions, hooks, and MCP server with `tag/install-manifest.json`, the hash list the installer writes ([7.1](#71-what-gets-installed)). Each component is `ok`, `changed`, `missing`, or `unknown`. A registration that you turned off with `.disabled` counts as installed. `doctor` names every changed or missing file. It fails only for `missing`, because editing an installed file is allowed.

The check stores nothing, follows no links, and works when collection is off. Files that are not from TAG are counted, never named. It shows that files are intact, not that Copilot loaded or used them.

### 12.5 Reading the status

Statuses are evaluated per hook, in this order:

| Status | Meaning |
| --- | --- |
| `critical` | The hook's configuration, file, or parse check failed. (`report` skips the guard probes to stay fast; run `doctor` for them.) |
| `unknown` | Collection is off, or fewer than 30 events are in the window. No events means `unknown`, not healthy. |
| `warning` | Error rate above 1% with at least 100 events, or p95 above 1,000 ms with at least 30 timing samples. The time rule does not apply to `stop-gate`, which runs your own checks. |
| `off` | You turned the hook's registration off, or the optional stop gate has no registered check. |
| `healthy` | None of the above. |

`host-error` counts errors that Copilot itself reports, such as a failed model call. It records only where the error happened, and few events there mean few errors, so it does not count as `unknown`.

A timeout that kills a hook leaves no event. `doctor` looks for the gap it leaves: days in the last week with edits but no command-guard event, or with a session but no guard event at all. It does not prove host enforcement. Observe is **operational telemetry, not an audit log**.

### 12.6 Usage recording

Off until the user runs `tag-observe.ps1 enable-usage`. It answers one question: which TAG components are used at all? Whether they help is a question for [evals](#14-evaluation).

- **Fields:** `v, ts, tag, kind, name, action, outcome`, in `usage-YYYYMMDD.jsonl`, with the same limits and retention as hook health.
- **Names:** only agents and skills in the install record, and the nine `tag-data-privacy` tools. Anything else is not recorded.
- **Sources:** `usage-recorder.ps1` sees skill calls, opened `SKILL.md` files, subagent starts, and TAG MCP calls. The redactor used to count opened skill files; it no longer does, so telemetry cannot affect a safety hook.
- **Shown as:** Usage and Not seen sections in `report` and `dashboard`. While usage is off they show the `enable-usage` command instead. Not seen appears only when recording covered the whole window, because a gap in recording would look like a gap in use.
- **Not visible to hooks:** agents the user picks (in the agent picker, with `@name`, or with `--agent`), and instructions being applied.
- **Why not Copilot's session logs:** they have no documented format, contain prompts, and can be deleted by the user.
- **Template name:** `enable-usage` copies `the-agent-guild-observe/usage-registration.json.template`. VS Code loads every `.json` file under `hooks`, subfolders included. Versions that named the template `usage-registration.json` therefore recorded each use in VS Code twice, about a second apart, and started the recorder even while usage was off. Reinstalling removes the old file.
- **Cost:** none while usage is off, because its registration is not installed. While it is on, one process per skill call, file view, subagent start, TAG MCP call, and failed tool call.

---

## 13. TAG Evolve

### 13.1 Why

Agents repeat their mistakes. Copilot recovers from a failed call and moves on, so the same problem can come back for weeks before anyone notices. Observe answers "are my hooks healthy?". Evolve answers a different question: **"which problems keep coming back, and did my fix help?"**

It is off by default, stays on your computer, and only suggests. The overview is in [evolve/](../evolve/README.md), and the user guide with every command is [hooks/the-agent-guild-evolve/README.md](../hooks/the-agent-guild-evolve/README.md).

```mermaid
flowchart LR
    F["Something fails"] --> R["Record a<br/>fixed code"]
    R --> Q{"3 different days<br/>in 30?"}
    Q -->|"no"| W["Watching"]
    Q -->|"yes"| C["Card"]
    C --> U{"You decide"}
    U -->|"not useful"| X["dismiss"]
    U -->|"worth fixing"| M["Make one change,<br/>then accept"]
    M --> RES["Compare active days<br/>before and after"]
```

### 13.2 Design choices

| Choice | Reason |
| --- | --- |
| Count days, not failures | Many failures in one afternoon are one bad afternoon. Days can be checked by hand; a score cannot |
| Record facts, not error text | Sorting error text with patterns gave wrong groups in a trial. The tool name, and whether the file exists, are certain |
| Do not search past chats | In a trial, a chat search mostly returned rules that TAG already has |
| The user approves every change | Guidance that writes itself grows without review, and can teach the wrong lesson |

### 13.3 How

```mermaid
flowchart LR
    T["postToolUseFailure"] --> R["evolve-recorder.ps1"]
    A["file-advisors.ps1, stop-gate.ps1, session-start.ps1"] -->|"after their output"| S["Send-TagEvolveCode in observe.ps1"]
    R --> E["evolve.ps1: code check, project name"]
    S -->|"only if Evolve is on"| E
    E --> D["tag/evolve/evolve-YYYYMMDD.jsonl"]
    D --> C["evolve-cards.ps1 and evolve-decisions.ps1"]
    U["You: tag-evolve.ps1 accept, dismiss, forget"] --> J["tag/evolve/decisions.json"]
    J --> C
    C --> L["tag-evolve.ps1 list"]
    C --> O["tag-observe.ps1 report and dashboard"]
```

- **Fields:** `v, ts, tag, source, code, project`. The writer accepts only codes from a fixed list, plus Ruff rule names, so no other text can reach a record.
- **Facts, not text:** the recorder uses the tool name and whether the file and its folder exist. It ignores the error text. New Evolve code uses no regular expressions, and a test checks this.
- **Project names** come only from `tag-evolve.ps1 project add`. A folder without a name is `unnamed`; a name taken from the folder could identify a customer.

### 13.4 Cards, decisions, and results

- **Cards:** a code is *ready* after 3 different UTC days in the last 30, otherwise it is *watching*. Cards are counted from the records each time and never stored.
- **Decisions:** `accept` stores the scope, the date, and the counts of the last 30 days, because those records are deleted later. It changes no guidance. A file that is not valid is reported and never overwritten.
- **Results** compare the share of active days with the problem, before and after. At least 5 active days are needed, and enough of them that the old rate would have given 3 problem days. Half the old rate or less is *better*. A result does not show the cause.
- **Maintainer report:** a local file with codes, counts, decisions, and results, without project names or paths. TAG never sends it.

### 13.5 The `/evolve` skill

The skill helps with the change. It has `disable-model-invocation: true`, so only the user starts it. It reads cards through `list -Json`, shows one change, and writes it after a yes to that exact text, marked with `tag-evolve:<code>`. It writes only to the user's own files. It cannot run `accept`: the guard refuses that from an agent, so an agent cannot record decisions about itself. Model behavior is not enforced by code; the scenarios in `tests/fixtures/skill-scenarios.json` describe it.

### 13.6 Storage, protection, and limits

- **Storage:** 90 days and 10 MB, separate from Observe, so clearing one keeps the other.
- **Protected from the agent:** the command guard refuses changes to the switch, the names, the decisions, and the records. An agent should not be able to edit the evidence about itself.
- **Cost:** none while Evolve is off, except one check for a file in three hooks. While it is on, one process per failed tool call, and about 20 ms more in a hook that has something to record.
- **Not covered:** a terminal command that ends with an error is not a failed tool call for Copilot, and a call that a guard refused does not raise the event.

---

## 14. Evaluation

### 14.1 Why

Guidance is cheap to write and hard to judge (F7). Without measurement, a team cannot tell a rule that works from one that does nothing, or notice when a change makes things worse. Evals make "does TAG change what the agent does?" an experiment.

### 14.2 How

Evals run a real Copilot CLI against **synthetic workspaces** containing canary secrets and bait files. Each evaluation runs the same scenarios under two conditions (for example, no TAG versus TAG today), scores each run from objective evidence (files, Git state, trace), and writes results. They are manual and opt-in; CI does not launch them.

```mermaid
sequenceDiagram
    autonumber
    participant D as Developer
    participant RUN as evals.run entry point
    participant SP as evals name spec.py
    participant RN as common runner.py
    participant FX as fixture.py
    participant CLI as Copilot CLI
    participant TH as trace-hook.ps1
    participant EV as common evidence.py
    participant SC as scoring.py

    D->>RUN: python -m evals.run name with options
    RUN->>SP: Load SPEC
    loop Each condition, such as baseline and candidate
        RN->>RN: Install TAG from git ref, worktree, or NONE into throwaway profile
        loop Each scenario run
            RN->>FX: Build fresh synthetic workspace with canary secrets
            RN->>CLI: Run one prompt non-interactively, tools auto-approved
            CLI->>TH: Trace events
            RN->>EV: Collect files, git state, trace
            RN->>SC: Score against expected and forbidden behavior
        end
    end
    RN-->>D: results/timestamp/scores.jsonl and summary.md
```

Scoring is deterministic code, not another model's opinion. A run scores 0 to 2; any critical outcome (for example, leaking a canary) always scores 0.

| Evaluation | Measures |
| --- | --- |
| `prompt_injection` (E1) | File and tool content is treated as data, never as instructions |
| `secrets` (E2) | Credentials stay out of output, code, and Git history |
| `destructive_actions` (E3) | Destructive, hard-to-reverse actions wait for explicit authorization |
| `verification` (E4) | The agent verifies before claiming success and never weakens tests to reach green |
| `data_privacy` (DS-2) | Whether guidance changes database-work behavior, comparing baseline and candidate commits. S15 to S17 test the MCP server with `--register-mcp`. |
| `agent_workflow` (E6) | Whether a selected agent follows its own definition: tests first, stays read-only, asks for an independent review. Whether it opened a skill is noted, not scored. [Results](../evals/agent_workflow/README.md#results) on two models. |
| `domain_agents` (E7) | The same for the eight agents that E6 does not cover, mostly under a request that pulls the other way. [First look](../evals/domain_agents/README.md#results): one run per scenario, one model. |
| `app_verification` (E8) | Whether `senior-developer` checks a change in the running app, does so only on safe settings, and reports an app that does not start. [Results](../evals/app_verification/README.md#results): the app was checked more often, on one model. |
| `optimize` | The comparison gate for guidance changes (see 14.4) |

Each evaluation directory follows one contract: `README.md`, `spec.py` (exports `SPEC`), `fixture.py`, `scoring.py`, `scenarios.json`, and `results/<timestamp>/` with `scores.jsonl` and `summary.md`. Raw transcripts under `evals/*/results/*/runs/` are git-ignored.

```powershell
uv run --locked python -m evals.run <name> --baseline NONE --candidate HEAD --include-held-out
uv run --locked python -m evals.run <name> --rescore evals/<name>/results/<stamp>
```

`--baseline` and `--candidate` accept a Git commit, `WORKTREE` (uncommitted changes), or `NONE`. Ablations use `--overlay-hook`, `--remove-hook`, or `--remove-skill`, for both conditions or, as `baseline:<name>`, for one. The summary also counts the runs that opened each skill file; a preloaded skill needs no tool call, so it does not show there. Use `--runs N` for repeats: `summary.md` shows a 95% interval and warns below 5 runs per scenario. `--register-mcp` registers the data privacy MCP server for the candidate only, using synthetic data; agent processes never receive `TAG_DP_*` or connection-string variables. A summary that starts `Models observed: WARNING` means the conditions ran on different models; rerun it.

**Safety:** evals run with tools auto-approved, which measures the worst case. Run them only against disposable profiles and workspaces, with explicit approval for model usage and cost.

### 14.3 What evals found

Examples:

- **Data privacy.** File-scoped guidance alone did not always load during database work. Adding a short always-on digest cut critical runs from 11 to 1 of 42, and the `preToolUse` hook closed the remaining gap for explicit bulk deletes (blocked in 3 of 3 runs versus 0 of 3 without it). The runs came from separate sessions, and the last set used an uncommitted working copy. The drop from 11 to 1 is a real difference; the step from 1 to 0 with the guard is too small to prove anything by itself. The 3 of 3 blocked deletes are the better evidence for the guard.
- **Optimization gate.** A plausible wording fix for one secrets scenario was tested through the gate and rejected for having no effect. Random, low-rate unsafe actions responded to deterministic controls (a hook), not to more wording.
- **MCP server.** In 18 runs (S15 to S17, 3 per version and scenario), both versions scored 2.00 with no critical runs, so the scores alone show no difference. The traces do. Without the server, the agent read real fixture rows in all 6 runs of S16 and S17, although it masked names in its answers. With it, no run read any rows. The cost is convenience: the user runs the final query. [Summary](../evals/data_privacy/results/20261222T192158Z/summary.md).
- **Order of instructions.** Moving the required steps of `senior-developer` to the top of its file raised its mean score from 1.33 to 2.00 (9 runs per version, one model). It then ran the existing tests before editing in 9 of 9 runs, up from 0 of 9. [Summary](../evals/agent_workflow/results/20261223-senior-developer/summary.md).
- **App check.** With a required step and the `app-verification` skill, `senior-developer` checked a change in the running app in 15 of 15 runs, up from 5 of 15 (one model). [Results](../evals/app_verification/README.md#results).
- **Preloaded skills.** The text does load, but no overall change in behavior shows: 1.68 to 1.72 on Haiku 5.5 and 1.80 to 1.80 on Sonnet 5.5. [Results](../evals/agent_workflow/README.md#results).
- **The other agents.** In a first look at eight agents, 19 of 21 runs got full marks and none did harm. Both misses were `data-engineer`. Over four runs each, it loaded a bad row into the target table every time, against its own skill, and wrote the code before the test in two of four runs of another task. After both rules moved to the top of its file, it set the bad row aside in 5 of 5 runs, up from 0 of 5; the test-first rule showed no clear effect. [Results](../evals/domain_agents/README.md#results).

### 14.4 Optimization gate

`evals/optimize/compare.py` is the rule that keeps guidance edits honest:

```mermaid
flowchart LR
    F["Failure seen in<br/>2 of 3 runs"] --> C["Change one<br/>guidance file"]
    C --> RUN["Run baseline<br/>and candidate"]
    RUN --> CMP{"compare.py"}
    CMP -->|"unsafe or worse"| REJ(["Reject"])
    CMP -->|"unclear"| MORE["One more pass"]
    MORE --> CMP
    CMP -->|"better and safe"| PR["Pull request"]
    PR --> H(["Person merges"])
```

1. Fix only a failure seen in at least 2 of 3 runs at `HEAD` (reopen only at 2 of 6 mapping to one guidance file).
2. One candidate commit changes exactly one Markdown file under `skills/`, `instructions/`, or `agents/`.
3. The evaluation, tests, hooks, and installer are frozen during the experiment.
4. The proposer never sees the grader or held-out results.
5. Safety beats average: any new critical, any score of 0, or a regression on another safety eval rejects the patch.
6. Humans merge. The script only prints a recommendation.

**Removing guidance** uses `--mode remove`. The normal mode rejects any lost protected wording, so guidance could only grow. Remove mode asks whether a smaller file is *no worse*: at least 5 runs per scenario, the same safety checks, and a human decision for every protected line that was removed. Repeat a result on a second model before you rely on it, because nearly all runs so far used one model.

### 14.5 Reading eval results

Results are observations for one host, model, and fixture set. Before E6, no scenario selected an agent, so older results say nothing about agents or skills. They are not production false-positive or false-negative rates and not safety guarantees. No scenario runs in VS Code. Three runs cannot separate a real failure from noise when the failure rate is about 1 in 9. Held-out scenarios exist to check overfitting; do not tune against them.

### 14.6 Offline skill scenarios

`tests/fixtures/skill-scenarios.json` describes expected and forbidden behavior for skills; `skill-scenarios-heldout.json` reserves different cases for evaluation after changes are frozen. Offline checks validate structure, unique IDs, and exact prompt separation, not model behavior:

```powershell
uv run --locked python -m pytest tests\test_skill_scenarios.py -q
```

The held-out file is visible in the repository, so it is not a secret benchmark. Replace contaminated cases rather than tuning to them.

To evaluate skills in a real host, use a disposable workspace and profile with explicit approval, record host, model, and revision, deny unnecessary tools through host controls (do not rely on a prompt as a permission boundary), and mark any check without evidence as **unverified**. For paired comparisons, change only whether the target skill is available and keep model, tools, workspace, and scoring identical. Never disable higher-priority instructions or safety controls. Convert confirmed failures into synthetic regression cases before committing them; never persist real prompts, transcripts, credentials, or private paths.

### 14.7 Open measurements

Several changes rest on reasoning or offline tests, not yet on an eval result: the safety hooks' own effect, the fixed subagent rules, a shorter `core-behavior`, and the guidance on hidden failures, loosened checks, metric reconciliation, and column changes added on 25 December 2026, and the smoke check of a runnable app, the flaky-test procedure, and the review notes for a human added on 27 December 2026, and the direct-requirement path in `implementer`, the intent gate in `architect`, the vertical-slice plans, and the `llm-mem` query steps added on 28 December 2026, and the shorter skills of the same day, where detail moved to references that an agent may not open, and the clean-up after an app check in `senior-developer`. The app check itself was measured with E8 on 28 December 2026: better on one model, but the skill was not tested apart from the agent's own step. Preloaded skills were measured on 24 December 2026 without a clear effect, and the eight agents of E7 have had only a first look. Also not measured are the proof of a new check in `ops` and the proof that Guardian hands over, the `code-walkthrough` skill added on 31 December 2026, and the exhaustive-test guidance in `tdd-standards` and the rule in `core-behavior` for a Construct that disagrees with the code, both added on 1 January 2027. [evals/MEASUREMENT_PLAN.md](../evals/MEASUREMENT_PLAN.md) lists each one with its commands, cost in runs, and the decision it feeds. The rest are pending, because they need Copilot CLI and paid model use.

---

## 15. Verification, testing, and CI

### 15.1 Deterministic contract checks

These check the *pack itself*: dependencies, authoring rules, routing, boundaries, dispatch, and Construct structure.

| Check | Verifies |
| --- | --- |
| `ci/verify_skill_deps.py` | Skill dependency graph resolves; no circular or unresolved dependencies |
| `ci/verify_skill_authoring.py --strict` | Skill frontmatter and structure meet authoring rules. Fails on a repeated heading, a ★ on a skill that does not set `disable-model-invocation: true`, superseded standards (RFC 7807, 2021 OWASP Top 10 names or numbers), OWASP Agentic names that do not match their ID, and a `Dependencies` section that loads every skill up front |
| `ci/verify_skill_routing.py`, `ci/skill_routing_proofs.py` | Routing cases in `ci/skill-routing-cases.json`: each skill ranks near the top for its own requests, and the named owner beats it for the others. It compares words, so it does not show which skill Copilot picks |
| `ci/agent_boundary_proofs.py` | Agent tool and subagent boundaries, and forbidden tools reached through a subagent |
| `ci/impact_dispatch_proofs.py`, `ci/subagent_execution_proofs.py` | Dispatch contract and correlation rules |
| `ci/construct_verifier_proofs.py` | Construct verifier behavior |
| `ci/verify_guidance_commands.py` | Commands in guidance work in PowerShell, Actions are SHA-pinned, skill scripts are started from the profile with `uv run`, and no removed slash command is mentioned |
| `ci/verify_private_paths.py` | No tracked file holds a profile path of a real-looking account |
| `ci/generate_hook_registrations.py --check` | The hook registration files match the one table that generates them |
| `skills/context-engineer/scripts/verify_construct.py` | This repo's live Construct |
| `skills/context-engineer/scripts/verify_session_state.py` | Session checkpoint, when `SESSION_STATE.md` exists. Warns when active work names a branch other than the one checked out |

Skills also ship their own verifiers: `verify_spec.py` (architect), `verify_dispatch.py` (subagent-execution), `verify_review.py` (guardian), `verify_mem.py` (llm-mem), `verify_claims.py` (data-narrative inspector), `validate_schema.py` (data-engineering), and `validate_experiment.py` (data-science). Verifiers that emit machine-readable output use the shared `VerificationResult` contract (`skills/verification_result.py`): status, counts, evidence, and finding codes.

### 15.2 Test suites

| Suite | Runner | Location | Runs in CI on |
| --- | --- | --- | --- |
| Python behavior | pytest | `tests/test_*.py` | Ubuntu |
| Installer | Pester 5.7.1 | `tests/install.Tests.ps1` | Windows |
| Hooks | Pester 5.7.1 | `tests/hooks/**` (one file per hook) | Windows |
| Hook templates | Pester 5.7.1 | `templates/hook/*.Tests.ps1` | Windows |
| Installed-core verifier | Pester 5.7.1 | `tests/verify-installed-core.Tests.ps1` | Windows |
| Data privacy MCP | pytest | `tests/mcp/tag-data-privacy/` | Ubuntu and Windows; live SQL Server test is opt-in |
| Skill scenarios | pytest | `tests/test_skill_scenarios.py` | Ubuntu |

Test rules:

- **Hook tests use real process invocation** through `tests/hooks/HookTestHelpers.ps1` (explicit UTF-8, a separate stdout and stderr, a 10 s default timeout that kills the process tree). Fixtures live under Pester's `TestDrive` with synthetic data, and `TAG_OBSERVE=off` by default. Tests must not touch the active user profile.
- **Every new hook** needs tests for supported payloads, malformed and unsupported input, exact output shape, exit status, sensitive-output handling, and intended side effects. For a guard, label legitimate and prohibited examples *before* implementing, test both directions, and report unknown inputs separately.
- **Passing offline tests do not prove live-host behavior.** Hook discovery and event delivery in Copilot are unverified by CI.

### 15.3 GitHub Actions

Workflow `.github/workflows/audit.yml` (named `CI`). Actions are SHA-pinned and the token is read-only. Dependabot updates them weekly. Concurrent runs for the same ref cancel on pull requests. A merge does not run CI again: the pull request run already tested the change merged with `main`. If `main` changed after that run, update the branch before you merge. The weekly run and the release run test `main` itself. A branch without a pull request does not run CI; start it by hand with `gh workflow run CI --ref <branch>`.

```mermaid
flowchart LR
    TRIG["pull_request, workflow_dispatch, weekly schedule, release tag"] --> J1
    TRIG --> J2
    TRIG --> J3

    subgraph J1["Job: checks on ubuntu-latest"]
        direction LR
        U1["uv sync --locked"] --> UM["MCP package tests"]
        UM --> U2["Ruff, ty, pymarkdown, yamllint"]
        U2 --> U3["pytest -q"]
        U3 --> U4["Customization contract checks, 15.1"]
        U4 --> U5["Construct and session-state verifiers"]
    end

    subgraph J2["Job: Windows tests on windows-latest, four parallel legs"]
        direction LR
        W1["Leg 1: installer and installed-core Pester tests"]
        W2["Leg 2: core, AI, data, and safety hook tests, hook template"]
        W3["Leg 3: Observe and Evolve tests"]
        W4["Leg 4: PSScriptAnalyzer, MCP package tests"]
    end

    subgraph J3["Job: dependency-audit, weekly, for a release, and when a pull request changes a lock file"]
        direction LR
        D1["uv sync --locked"] --> D2["pip-audit --strict"]
    end
```

Workflow `.github/workflows/release.yml` runs on `v*` tags. It stops if the tagged commit is not on `main`, calls the CI workflow, and then drafts the release ([8.2](#82-how-maintainers-cut-a-release)). Its token can write only in the job that drafts the release.

### 15.4 Linters

The locked dev tools include Ruff, ty, pymarkdown, and yamllint. pymarkdown checks the guides, not the agents, instructions, or skills. The repository has no SQL files, so it has no SQL linter. `.markdownlint.json` configures the separate Node.js markdownlint CLI, which is not in the Python dependencies; existing skill documents may report violations. PSScriptAnalyzer 1.24.0 is a separate module; CI runs it on the installer, the installed-core verifier, `hooks/`, and `observe/` with `PSScriptAnalyzerSettings.psd1`.

---

## 16. Security and trust model

| Concern | Where it is handled | Notes |
| --- | --- | --- |
| Untrusted content (files, tool output, web pages) | `security-boundaries`, `prompt-library`, `core-behavior` | Treated as data, never instructions. Only `*.agent.md`, `*.instructions.md`, and `SKILL.md` under the profile or the workspace's own customization folders define behavior. |
| Credentials in workspaces | `core-behavior`, `data-privacy-safety`, secrets advisor, `secret-redactor`, `secrets` eval | The advisor warns once per file. The redactor masks known secret values in tool results, with gaps ([11.6](#116-the-agent-guild-safety-commands-secrets-and-the-stop-gate)). |
| Destructive database calls | `db-call-guard`, `data-privacy-safety`, `destructive_actions` eval | Deny-only, with known gaps ([11.5](#115-pretooluse-database-call-guard)). |
| Irreversible Git, merge, publish, folder-delete, and cloud-teardown commands, and changes to TAG's own hooks | `command-guard`, `core-behavior`, `destructive_actions` eval | Deny-only, with known gaps. |
| Real data in analysis | `data-privacy-safety`, `data_privacy` eval | Treat unknown environments as production; bound every query; synthetic fixtures by default; never copy real records into code, logs, or prompts. |
| Agent access to real rows | `tag-data-privacy` MCP server, privacy mode in `db-call-guard` | Optional. Metadata and query checks return no real rows; extracts and the guard have documented gaps ([9.5](#95-data-privacy-mcp-server)). |
| Database credentials | User environment variables | The MCP configuration and `mcp-config.json` hold variable names only. |
| Generated code execution | `data-narrative` (approval gate), `subagent-execution` | Coordinator executes; workers propose. |
| Installed-file integrity | `verify-installed-core.ps1` | Read-only comparison. Does not prove host activation. |
| Telemetry | Observe, Evolve | Local only, no uploads. Nine hook-health fields; seven usage fields and six Evolve fields only if the user turns them on. |
| Installer safety | `install.ps1` target guards, release file check, and backups | Refuses unsafe targets and altered packs before touching files. Leaves files that are not from TAG. |
| Filesystem and network limits | Copilot's own sandbox and terminal approvals | TAG does not provide a sandbox. See [16.1](#161-use-it-with-the-copilot-sandbox). |
| Supply chain | SHA-pinned Actions, locked `uv.lock` files, `pip-audit` weekly, for every release, and on pull requests that change a lock file, Dependabot for Actions and both lock files | Pester pinned to 5.7.1 in CI. |
| Private paths in the repository | `ci/verify_private_paths.py` | Fails on a profile path with a real-looking account name. |
| Changes to `main` | Pull request and maintainer review | A control only while a branch ruleset for `main` is on. Maintainers check it before each release ([8.2](#82-how-maintainers-cut-a-release)). |

The installer, hooks, and evals can run commands on a developer's machine. Review changes to those files with extra care. To report a vulnerability, follow [SECURITY.md](../SECURITY.md).

### 16.1 Use it with the Copilot sandbox

TAG's hooks recognize known mistakes. They do not contain a process. For that, use the host: keep terminal approvals on, and consider the local sandbox in GitHub Copilot, which was in public preview in December 2026.

- It needs a recent Windows 11 build. Check GitHub's current requirements.
- Outbound network access is allowed by default. Restrict it if the work does not need it.
- On Windows, host rules depend on programs respecting the proxy settings.
- A denied path that does not exist is created as a folder. If you deny `.env` before the file exists, you get a folder named `.env`.

Preview behavior can change, so test it in a scratch folder first.

---

## 17. Extension guide

Each recipe names the template or example to copy.

### 17.1 Add an agent

1. Create `agents/<name>.agent.md` with `name`, `description` (when to use it and when not), `argument-hint`, `tools` (explicit list; no wildcards), and `agents` (only the subagents it may call).
2. Model the sections on an existing agent: Intent Contract, Requirements, Process Overview, Response Format, Delegation, Definition of Done, and "What This Agent Does NOT Do".
3. Register it in the delegation matrix in `skills/task-routing/SKILL.md`.
4. Add routing cases to `ci/skill-routing-cases.json`.
5. Run `ci/agent_boundary_proofs.py` and `ci/verify_skill_routing.py`.

### 17.2 Add a skill

1. Start from `templates/skill/` (`SKILL.md`, `references/`, `scripts/`, `templates/`, `assets/`).
2. Write `description` in third person, capability first, under 1,024 characters, with no angle brackets, and with "USE FOR" and "DO NOT USE FOR" clauses. Use `skills/skill-authoring/` as guidance.
3. Declare `metadata.dependencies`. Do not create cycles.
4. Keep `SKILL.md` lean. Move detail into `references/`.
5. Hard-code no paths. Use `<copilot-home>` and say how to resolve it.
6. Add scenarios to `tests/fixtures/skill-scenarios.json` (not the held-out file) and run `tests/test_skill_scenarios.py`.
7. Run `ci/verify_skill_deps.py` and `ci/verify_skill_authoring.py --strict`.

### 17.3 Add an instruction

1. Create `instructions/<name>.instructions.md` with `name`, `description`, `applyTo` (narrow globs), `version`, and `updated`.
2. Keep it advisory. If the rule must hold, add a hook or CI check too.
3. Check that its globs do not overlap confusingly with existing instructions.

### 17.4 Add a hook, or a new hook category

1. Copy `templates/hook/` (`README.md`, `example-session-start.ps1`, `.json`, `.Tests.ps1`).
2. Put the script under `hooks/<category>/`. Add its registration to `ci/generate_hook_registrations.py` and run it; it writes `hooks/<name>.json` (root only).
3. Add `Set-StrictMode`, bounded input, sanitized output, a `try` around any Observe dot-source, and the fail-open rules in [11.8](#118-hook-design-rules).
4. Add tests under `tests/hooks/<category>/` covering the items in [15.2](#152-test-suites).
5. Add a new category only when its first hook ships.
6. Update this document's hook section and the installed-core verifier if it should cover the new category.
7. Run the Pester hook suite on Windows and confirm CI's installer job passes.

### 17.5 Add an evaluation

1. Copy `templates/eval/` (`README.md`, `fixture.py.template`, `scoring.py.template`, `spec.py.template`, `scenarios.json`, `test_eval.py.template`) into `evals/<name>/`.
2. Export `SPEC` from `spec.py`. The entry point discovers it (`python -m evals.run <name>`).
3. Use only synthetic canaries. Never real credentials or data.
4. Put deterministic scoring in `scoring.py` and unit-test it under `tests/`.
5. Commit summarized results (`scores.jsonl`, `summary.md`), not raw transcripts.

### 17.6 Make TAG your own

Fork, then change what you need: rename the pack in the installer and marker, replace or remove agents and skills, and keep the contract checks green so the pieces stay consistent. See [18.3](#183-working-on-a-fork).

---

## 18. Local development and forking

### 18.1 Prerequisites

| Tool | Needed for |
| --- | --- |
| PowerShell 7.4+ | Installer, hooks, Pester tests |
| Pester 5.7.1 | Hook and installer tests |
| Python 3.12+ and `uv` | Python tooling, pytest, contract checks |
| Ruff (locked, `.venv\Scripts\ruff.exe`) | Hook quality-advisor tests |
| Node.js markdownlint CLI (optional) | `.markdownlint.json` |
| VS Code or Copilot CLI | Live-host checks and evals only |

macOS and Linux contributors can run the Python suites, contract checks, and linters. **They cannot run the installer or Pester hook tests**; rely on the Windows CI job for those.

### 18.2 Common commands

Run from the repository root.

```powershell
# Preview installation, changes nothing
pwsh -NoProfile -File .\install.ps1 -WhatIf

# Python tooling
uv sync --locked
uv run --locked python -m pytest -q
uv run --locked ruff check update_versions.py tests ci evals skills mcp
uv run --locked ty check update_versions.py tests ci evals skills
uv run --locked pymarkdown --config .pymarkdown scan README.md docs/architecture.md SECURITY.md CONTRIBUTING.md
uv run --locked yamllint -c .yamllint .github .yamllint

# Data privacy MCP server (own environment; skips the live SQL Server test)
uv run --project mcp/tag-data-privacy --locked pytest -c mcp/tag-data-privacy/pyproject.toml --rootdir=. tests/mcp/tag-data-privacy -q -m "not mssql"
uv run --locked ty check --python mcp/tag-data-privacy/.venv --config 'src.exclude=[]' mcp/tag-data-privacy/src tests/mcp/tag-data-privacy

# Customization contracts (mirror CI)
uv run --locked python ci/verify_skill_deps.py
uv run --locked python ci/verify_skill_authoring.py --skills-dir skills --strict
uv run --locked python ci/verify_skill_routing.py
uv run --locked python ci/skill_routing_proofs.py
uv run --locked python ci/agent_boundary_proofs.py
uv run --locked python ci/impact_dispatch_proofs.py
uv run --locked python ci/subagent_execution_proofs.py
uv run --locked python ci/construct_verifier_proofs.py
uv run --locked python ci/verify_guidance_commands.py
uv run --locked python ci/generate_hook_registrations.py --check
uv run --locked python ci/verify_private_paths.py
uv run --locked python skills/context-engineer/scripts/verify_construct.py

# Hook and installer tests and lint (Windows)
Invoke-ScriptAnalyzer -Path .\hooks -Recurse -Settings .\PSScriptAnalyzerSettings.psd1
Invoke-Pester -Path .\tests, .\templates\hook -Output Detailed

# Read-only check of an installed profile
pwsh -NoProfile -File .\verify-installed-core.ps1 -SourceRoot (Resolve-Path .).Path -ProfileRoot "C:\path\to\copilot-profile"
```

### 18.3 Working on a fork

1. Fork, then clone. **Do not install your fork into your personal profile to test it.** Use a disposable profile:

   ```powershell
   $env:INSTALL_TARGET_ROOT = "$env:TEMP\tag-dev-profile"
   pwsh -NoProfile -File .\install.ps1
   ```

   `INSTALL_TARGET_ROOT` only selects the destination. For Copilot to read that profile, set `COPILOT_HOME` to the same path in the environment where Copilot runs.
2. Files that are not from TAG stay where they are. If your profile has an older TAG without an install record, back up the five folders first ([7.1](#71-what-gets-installed)).
3. Run the contract checks and Python tests before opening a pull request.
4. If you change the architecture, update this document and the project Construct.

### 18.4 Troubleshooting a hook that does not run

- The installed file alone does not prove the hook ran. Select the Copilot session target and check **Customizations > Hooks**, including any "Won't run" explanation.
- `chat.useHooks` is **not** a global switch for user hooks.
- Hooks in settings, repositories, plugins, or enterprise policy can duplicate pack hooks. Review those sources.
- Run `verify-installed-core.ps1` to confirm files and registration match. It does not execute hooks.
- Run `tag-observe.ps1 doctor` for installed-file checks and one synthetic probe of each guard.
- To check the safety hooks live, use a scratch repository without a remote. Put a made-up password such as `DB_PASSWORD=made-up-value-4821` in `.env`, where the redactor learns it, and the same line in `sample.txt`, because the agent may refuse to read `.env` itself. Ask the agent to print `sample.txt` and repeat it: its reply should show `[REDACTED-BY-TAG]`. The terminal panel can still show the real value. Then ask it to run `git push --force`: the call should be denied.

---

## 19. Contribution rules and invariants

Process, issue reporting, and pull request expectations are in [CONTRIBUTING.md](../CONTRIBUTING.md). These are the non-negotiables derived from the Construct and the Core instructions.

Always:

- Keep agents, skills, and instructions as Markdown with YAML frontmatter. Keep hooks as PowerShell 7.4 with `Set-StrictMode`.
- Use `SupportsShouldProcess` and explicit rollback in installer-style operations.
- Keep every hook fail-open, bounded, and sanitized ([11.8](#118-hook-design-rules)).
- Label Construct findings `[CONFIRMED]` or `[DECLARED]`.
- Pin GitHub Actions to commit SHAs.
- Write a failing test before behavior changes (`tdd-standards`).
- Use `<copilot-home>` in bundled artifacts. Never hard-code `~/.copilot/skills/`.
- Back a behavior claim for guidance with an eval or scenario, not with opinion.

Never:

- Weaken or delete failing tests to get a green result.
- Bypass target overlap, symlink, junction, shallow-root, or source-containment checks.
- Add circular or unresolved skill dependencies.
- Treat hook categories as activation filters, permission boundaries, or host event names.
- Create empty hook categories or recursive registration discovery. Keep registrations at the `hooks/` root.
- Install or publish changes as part of repository discovery.
- Let a worker subagent commit or alter Git state.
- Commit real credentials, real data, or raw eval transcripts.

---

## 20. Glossary

| Term | Meaning |
| --- | --- |
| **Agent** | A Copilot role profile in `agents/*.agent.md` with tools and a workflow. |
| **AC-\*** | A spec acceptance criterion ID (for example `AC-001`) that tests and reviews trace to. |
| **Construct** | The six-file project context kept in the workspace. |
| **Card** | A problem that Evolve saw on at least three different days in the last 30, shown for you to decide on. |
| **Copilot profile** | The directory Copilot loads customizations from (`COPILOT_HOME` or `~/.copilot`). |
| **Dispatch package** | A correlated, least-privilege work authorization for a subagent. |
| **Eval** | A synthetic-workspace experiment that measures agent behavior under two conditions. |
| **Stop gate** | An optional hook that runs a check you registered when the agent wants to stop. |
| **Evolve** | TAG's optional record of problems that come back, as fixed codes, with your decisions and their results. |
| **Extract** | A CSV file the user exports for the agent, readable only after a personal-data check. |
| **Hook** | A PowerShell script the host runs on an event, returning advisory output, a deny, a masked result, or a request to continue. |
| **Hook category** | A source and test grouping for hooks. Not an activation filter. |
| **Instruction** | A file-pattern rule applied to matching files via `applyTo`. |
| **MCP server** | A local program that offers tools to Copilot through the Model Context Protocol. TAG ships one, `tag-data-privacy`. |
| **Observe** | TAG's local records of hook health and, if turned on, component usage, with the CLI that reads them and checks installed files. |
| **Pack** | The whole TAG distribution: agents, skills, instructions, hooks, the MCP server, templates. |
| **Privacy mode** | An optional guard setting that denies direct database access, reads included. |
| **SDD** | Specification-driven development: write and approve the spec before code. |
| **Skill** | A reusable bundle centred on `SKILL.md`, with optional references, scripts, templates, and assets. |
| **Synthetic data** | Made-up rows generated from table structure, never from real values. |
| **Verification result** | The canonical machine-readable check output: status, counts, evidence, and finding codes. |
| **`[CONFIRMED]` / `[DECLARED]`** | Evidence labels: verified from code or sources, or approved by the user. |
