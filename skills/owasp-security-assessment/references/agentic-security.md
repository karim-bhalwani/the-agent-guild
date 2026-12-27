# Agentic AI Security Reference

**Source**: OWASP Top 10 for Agentic Applications , OWASP GenAI Security Project initiative guidance. See `taxonomy.md` for status (community/initiative, not the flagship "OWASP Top 10").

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
| ASI07 | Broken Agent Authentication          |
| ASI08 | Lack of Human Oversight              |
| ASI09 | Agent Communication Manipulation     |
| ASI10 | Unmonitored Agent Behavior           |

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

## ASI06: Memory & Context Poisoning

Persistent corruption of stored context/RAG/embeddings vs. ASI01's direct, non-persistent manipulation.

- **Evidence**: see `checks/memory.md`.

## ASI07: Broken Agent Authentication

- **Evidence**: agent-to-agent auth mechanism, credential rotation, absence of shared/static long-lived secrets for agent identity.

## ASI08: Lack of Human Oversight

- **Evidence**: explicit approval gates before irreversible/high-impact actions, action/transaction limits, escalation paths when the agent is uncertain.

## ASI09: Agent Communication Manipulation

- **Evidence**: message integrity/authentication between agents, protection against forged or replayed inter-agent messages.

## ASI10: Unmonitored Agent Behavior

- **Evidence**: audit logging of agent decisions/actions, anomaly detection against expected behavioral baselines, alerting on deviation.

