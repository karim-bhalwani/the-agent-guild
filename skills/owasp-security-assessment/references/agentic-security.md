# Agentic AI Security Reference

**Source**: OWASP Top 10 for Agentic Applications 2026, OWASP GenAI Security Project initiative guidance. See `taxonomy.md` for status (community/initiative, not the flagship "OWASP Top 10").

Load this file when the target includes autonomous agents, tool/function calling, multi-agent (agent-to-agent) communication, or agent memory.

## Quick Reference

| ID    | Risk                                 |
| ----- | ------------------------------------ |
| ASI01 | Agent Goal Hijack                    |
| ASI02 | Tool Misuse & Exploitation           |
| ASI03 | Identity & Privilege Abuse           |
| ASI04 | Agentic Supply Chain Vulnerabilities |
| ASI05 | Unexpected Code Execution (RCE)      |
| ASI06 | Memory & Context Poisoning           |
| ASI07 | Insecure Inter-Agent Communication   |
| ASI08 | Cascading Failures                   |
| ASI09 | Human-Agent Trust Exploitation       |
| ASI10 | Rogue Agents                         |

Use these IDs with these names. The OWASP guide cites the 2025 LLM numbers (for example, LLM06:2025 Excessive Agency); this skill uses the 2026 numbers in `genai-security.md`.

A category can be not applicable, such as ASI07 for one agent that exchanges no messages with others. Say so and give the reason; do not count it as covered. Do not report a count such as "8 of 10 covered" as a security result: a control's name in the code does not show that the control runs on the path at risk.

## ASI01: Agent Goal Hijack

Multi-step behavioral redirection via prompt manipulation, deceptive tool output, poisoned external data, or forged agent-to-agent messages (distinct from LLM01's single-response scope).

- **Evidence**: instruction hierarchy enforcement (system > user > external input), action-vs-goal validation before execution, behavioral monitoring, sanitization of external data before agent consumption.
- **Maps to**: LLM01; see LLM03 when manipulation enables damaging agent actions.

## ASI02: Tool Misuse & Exploitation

- **Evidence**: tool inventory audited against least-tool principle, parameter schema validation, tool-output sanitization before re-consumption, rate/resource bounds, human approval on destructive calls.
- **Maps to**: LLM03. See `checks/tools.md`.

## ASI03: Identity & Privilege Abuse

- **Evidence**: distinct per-agent identities (not shared user credentials), scoped/time-bound delegated permissions, sandboxed per-session memory, per-action re-authorization for privileged ops.
- **Maps to**: LLM03 Excessive Agency; see LLM02 if sensitive information is disclosed.

For each agent and tool, record the identity and delegating principal, permitted
resources and actions, credential expiry, revocation owner and mechanism, and
required human approvals. Check how the host enforces each boundary and how
actions are attributed in audit logs. Record missing evidence as unverified;
do not include credentials or raw tokens in the assessment. Instructions alone
are not permission enforcement.

Workload Authorization Grant is an [IETF Internet-Draft](https://datatracker.ietf.org/doc/draft-carleton-workload-authz-grant/),
not a completed standard. Assess actual platform support rather than assuming
that a host implements it.

## ASI04: Agentic Supply Chain Vulnerabilities

Runtime composition (dynamic tool loading, MCP servers, agent registries) makes this a live, opaque supply chain alongside LLM04 Supply Chain.

- **Evidence**: signed/attested manifests and tool definitions, AI BOM, pinned/allowlisted dependencies, sandboxed execution, mTLS/PKI for inter-agent auth.
- **Known incident patterns** (cite only if directly evidenced in target, never assume by analogy): poisoned prompt template shipped in an extension release; malicious MCP server impersonating a legitimate service; tool-descriptor poisoning via metadata.
- See `checks/supply-chain.md`, `checks/mcp.md`.

## ASI05: Unexpected Code Execution (RCE)

- **Evidence**: separation of code generation from execution, sandboxed execution (containers/WASM), filesystem restriction, human approval for elevated execution, static analysis before auto-execution.
- **What counts as a sandbox**: a separate process, container, or VM; no root; no network unless allowed; no host files or agent credentials in reach; CPU, memory, and time limits. `exec` with restricted globals in the agent's own process is not a sandbox.

## ASI06: Memory & Context Poisoning

Persistent corruption of stored context/RAG/embeddings vs. ASI01's direct, non-persistent manipulation.

- **Evidence**: see `checks/memory.md`.

## ASI07: Insecure Inter-Agent Communication

Messages between agents that can be read, changed, forged, or replayed. ASI03 covers misuse of an agent's credentials; ASI07 covers the live exchange.

- **Evidence**: mutual authentication between agents, signed messages, encrypted channels, protection against replay (nonce plus expiry, checked before the action), authenticated discovery and registration of agents, pinned protocol versions.

## ASI08: Cascading Failures

One fault that spreads across agents, sessions, or workflows. Report the first defect under its own category (often ASI04, ASI06, or ASI07), and add ASI08 only when the evidence shows a path that spreads it.

- **Evidence**: validation between planner and executor, a policy check outside the model that denies the action when the check itself fails, circuit breakers, quotas and retry limits, checkpoints before output goes to the next agent.

## ASI09: Human-Agent Trust Exploitation

A person approves a harmful action because the agent sounds right. An approval step alone does not close this risk: inspect what the approver sees.

- **Evidence**: confirmation before irreversible or high-impact actions, a risk summary built by the application from the real action and its parameters and not from the model's own explanation, a preview that makes no network or state-changing call, visible source of the recommendation, a way to report suspicious behavior.
- **Maps to**: a missing approval gate on a tool is also ASI02. See `checks/tools.md`.

## ASI10: Rogue Agents

An agent that leaves its intended function or scope. ASI10 covers the drift and the missing containment, not the intrusion that started it.

- **Evidence**: audit log of actions and tool calls that the agent cannot change, comparison with an expected baseline and an alert on deviation, a tested way to stop the agent and revoke its credentials, limits on creating new agents.
