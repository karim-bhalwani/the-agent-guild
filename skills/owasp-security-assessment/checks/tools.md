# Check: Tools (Agent Tool/Function Calling)

**Purpose**: Verify agent tools are least-privileged, validated, and appropriately gated for destructive operations.

**When to use**: Any agent target with tool/function calling.

**What to inspect**: full tool inventory vs. actual task necessity, parameter schema validation before execution, tool-output sanitization before re-consumption by the agent, human-approval requirement on destructive/irreversible tools, rate/iteration limits, audit logging of invocations.

**Evidence to collect**: the declared tool list/permission scope for the agent; the specific code path enforcing (or not enforcing) approval before a destructive tool call; what the approval shows, and whether the application or the model wrote it.

**Common failure modes**: tools granted broader scope than the task needs, no schema validation on tool parameters, no human approval before delete/deploy/payment/admin actions, no cap on agent loop iterations, tool output trusted without validation before further action.

**Attack patterns**: tool parameter injection/manipulation, multi-tool chaining to reach unauthorized outcomes, feedback-loop exploitation.

**Validation strategy**: confirm the exact authorization/approval code path for any tool flagged as destructive; do not assume a tool is unguarded without checking.

**OWASP mappings**: LLM03 Excessive Agency; ASI02 Tool Misuse & Exploitation; ASI09 Human-Agent Trust Exploitation when the approval itself misleads the person.

**Remediation guidance**: apply least-tool principle, validate all parameters against schema, sanitize tool output, require human approval for destructive/irreversible actions, log all invocations with full input/output.

**False-positive considerations**: tools that are individually low-risk but were assumed dangerous based on name alone , verify actual capability from code, not naming.

