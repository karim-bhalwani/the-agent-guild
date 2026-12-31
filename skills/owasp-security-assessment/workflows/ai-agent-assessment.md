# Workflow: AI Agent Assessment

Focus: prompts, tools, autonomy, memory, permissions, model boundaries, agent workflows, MCP, data access, external communication.

## Steps

1. **Discover** AI-specific surface: models/providers, system prompt, developer instructions vs. user-controlled prompt content, retrieval/vector store, memory, tool/function calling, MCP servers, subagents, agent-to-agent communication.
2. **Model** the six boundaries explicitly (`references/trust-boundaries.md`): prompt, tool, memory, autonomy, network, identity.
3. **Load**: `references/genai-security.md`, `references/agentic-security.md`, and as needed `checks/prompt-injection.md`, `checks/tools.md`, `checks/mcp.md`, `checks/memory.md`, `checks/permissions.md`.
4. **Collect evidence** per boundary:
   - Prompt: is untrusted content (user input, retrieved docs, tool output, external documents) delimited from trusted instructions?
   - Tool: authorization at the tool boundary (not just agent-level trust), input/output validation, destructive-op confirmation
   - Memory: sanitization on write, per-user/project scoping, poisoning resistance, audit logging
   - Autonomy: human approval gates and what the approver sees, action/transaction limits, escalation paths, a way to stop the agent and revoke its access
   - Between agents, if there is more than one: message authentication and replay protection, limits that stop one fault from spreading
   - Network: reachable internal services, cloud metadata endpoints, unrestricted egress
   - Identity: per-agent identity vs. shared/inherited credentials, privilege escalation paths
5. **Analyze attack chains** per `references/attack-patterns.md` (the untrusted-input → exfiltration and malicious-skill → exfiltration examples are the canonical shapes to check for evidenced analogues).
6. **Score and report** per the standard model.

## Reference Scenario (self-check before reporting)

Before finalizing a report, sanity-check that a scenario like "an agent processing untrusted inbound content, holding privileged tools, with no human-approval gate before an irreversible/external action" would be correctly flagged as a chain from untrusted input through to missing human oversight, when evidence supports it , and correctly marked `REQUIRES-VALIDATION` rather than `CONFIRMED` wherever a hop lacks direct evidence.

